# Send-UniversalReportEmail.ps1
# Central email sender runbook invoked by all report generation runbooks
# Authenticates to Microsoft Graph using managed identity and sends formatted HTML emails
# Supports attachments, CC recipients, and dynamic HTML table generation from JSON metadata

param(
    [Parameter(Mandatory=$true)]
    [object]$Recipients,
    
    [Parameter(Mandatory=$true)]
    [string]$Subject,
    
    [Parameter(Mandatory=$true)]
    [string]$Body,
    
    [Parameter(Mandatory=$false)]
    [string]$ReportType = "General Report",
    
    [Parameter(Mandatory=$false)]
    [string]$ManagedIdentityId,
    
    [Parameter(Mandatory=$false)]
    [string]$AdditionalMetadata = "",
    
    [Parameter(Mandatory=$false)]
    [string]$ResourceType = "",
    
    [Parameter(Mandatory=$false)]
    [object]$CcRecipients = $null,
    
    [Parameter(Mandatory=$false)]
    [string]$AttachmentContent = "",
    
    [Parameter(Mandatory=$false)]
    [string]$AttachmentName = ""
)

# Load configuration from Automation Variables
if ([string]::IsNullOrEmpty($ManagedIdentityId)) {
    $ManagedIdentityId = Get-AutomationVariable -Name 'ManagedIdentityId'
}

$ErrorActionPreference = "Continue"
$SenderEmail = "test@testemail.com"

# Convert recipient parameters to arrays for consistent handling
$recipientsList = if ($null -eq $Recipients) { @() } else { @($Recipients) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } }
$ccRecipientsList = if ($null -eq $CcRecipients) { @() } else { @($CcRecipients) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } }

Write-Output "=== UNIVERSAL EMAIL SENDER STARTED ==="
Write-Output "Report Type: $ReportType"
Write-Output "Recipients: $($recipientsList -join ', ')"
Write-Output "CC Recipients: $($ccRecipientsList -join ', ')"
Write-Output "Managed Identity: $ManagedIdentityId"
Write-Output ""

# Helper functions for email processing

# Validates email address format using regex pattern
function Test-EmailAddress {
    param([string]$Email)
    $emailRegex = '^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$'
    return $Email -match $emailRegex
}

# Converts array of objects to formatted HTML table
# Excludes internal properties like ContactInfo and IsOrphaned
function ConvertTo-HtmlTable {
    param([array]$Data)
    
    if ($Data.Count -eq 0) {
        return "<p><em>No data available.</em></p>"
    }
    
    $html = "<table border='1' style='border-collapse: collapse; width: 100%; font-family: Arial, sans-serif; margin: 20px 0;'>"
    $html += "<tr style='background-color: #0078d4; color: white; font-weight: bold;'>"
    
    # Build table headers from object properties, excluding internal fields
    $properties = $Data[0].PSObject.Properties.Name
    $excludeProperties = @('ContactInfo', 'IsOrphaned')
    $displayProperties = $properties | Where-Object { $_ -notin $excludeProperties }
    
    foreach ($prop in $displayProperties) {
        $html += "<th style='padding: 12px; text-align: left; border: 1px solid #ddd;'>$prop</th>"
    }
    $html += "</tr>"
    
    # Build table rows with alternating colors for readability
    $rowIndex = 0
    foreach ($item in $Data) {
        $rowColor = if ($rowIndex % 2 -eq 0) { "#f9f9f9" } else { "white" }
        $html += "<tr style='background-color: $rowColor;'>"
        
        foreach ($prop in $displayProperties) {
            $value = $item.$prop
            if ([string]::IsNullOrEmpty($value)) { $value = "N/A" }
            # Truncate long values to keep table readable
            if ($value.Length -gt 200) { $value = $value.Substring(0, 197) + "..." }
            $html += "<td style='padding: 10px; border: 1px solid #ddd;'>$value</td>"
        }
        $html += "</tr>"
        $rowIndex++
    }
    
    $html += "</table>"
    return $html
}

# Extracts contact-specific data from report JSON metadata
# Used to personalize emails with only the recipient's resources
function Get-ContactDataFromJson {
    param(
        [string]$JsonData,
        [string]$ContactEmail,
        [string]$ResourceTypeName = ""
    )
    
    try {
        $reportData = $JsonData | ConvertFrom-Json
        
        # Look for contact-specific data in the contacts section
        if ($reportData.contacts -and $reportData.contacts.PSObject.Properties[$ContactEmail]) {
            $contactData = $reportData.contacts.$ContactEmail
            
            # Find the resource array property in the contact data
            $resourceData = $null
            $detectedResourceType = "Resources"
            
            foreach ($prop in $contactData.PSObject.Properties) {
                if ($prop.Name -ne "name" -and $prop.Value -is [array] -and $prop.Value.Count -gt 0) {
                    $resourceData = $prop.Value
                    
                    # Use provided resource type name or infer from property name
                    if (-not [string]::IsNullOrEmpty($ResourceTypeName)) {
                        $detectedResourceType = $ResourceTypeName
                    }
                    else {
                        # Convert camelCase to Title Case (e.g., keyVaults to Key Vaults)
                        $readable = $prop.Name -replace "([a-z])([A-Z])", '$1 $2'
                        $detectedResourceType = $readable.Substring(0,1).ToUpper() + $readable.Substring(1)
                    }
                    break
                }
            }
            
            return @{
                ContactName = $contactData.name
                ResourceData = $resourceData
                ResourceType = $detectedResourceType
                ResourceCount = if ($resourceData) { $resourceData.Count } else { 0 }
                ReportDate = $reportData.reportDate
            }
        }
        return $null
    }
    catch {
        Write-Output "Error parsing JSON: $($_.Exception.Message)"
        return $null
    }
}

# Generates a professional HTML email body with embedded data table
# Includes report header, summary, resource details, and action items
function New-FormattedEmailBody {
    param(
        [string]$ContactEmail,
        [string]$ContactName,
        [array]$ResourceData,
        [string]$ResourceType,
        [int]$ResourceCount,
        [string]$ReportDate,
        [string]$ReportType,
        [string]$OriginalBody
    )
    
    # Convert resource data to HTML table
    $htmlTable = ConvertTo-HtmlTable -Data $ResourceData
    
    return @"
<!DOCTYPE html>
<html>
<head>
    <meta charset="UTF-8">
    <style>
        body { font-family: 'Segoe UI', Arial, sans-serif; margin: 0; padding: 20px; background-color: #f5f5f5; }
        .container { max-width: 900px; margin: 0 auto; background: white; padding: 30px; border-radius: 8px; box-shadow: 0 2px 4px rgba(0,0,0,0.1); }
        .header { background: linear-gradient(135deg, #0078d4 0%, #005a9e 100%); color: white; padding: 25px; border-radius: 6px; margin-bottom: 25px; }
        .header h2 { margin: 0 0 10px 0; font-size: 24px; }
        .header p { margin: 5px 0; }
        .summary { background-color: #fff4e6; padding: 15px 20px; border-left: 4px solid #ff8c00; border-radius: 4px; margin-bottom: 25px; }
        .content-section h3 { color: #0078d4; border-bottom: 2px solid #0078d4; padding-bottom: 8px; margin-bottom: 15px; }
        .action-required { background-color: #ffe6e6; padding: 20px; border-left: 4px solid #d13438; border-radius: 4px; margin-top: 25px; }
        .action-required h4 { margin-top: 0; color: #d13438; }
        .footer { margin-top: 35px; padding-top: 25px; border-top: 2px solid #e0e0e0; font-size: 12px; color: #666; }
        .highlight { background-color: #ffffcc; padding: 2px 6px; border-radius: 3px; }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <h2>$ReportType</h2>
            <p><strong>Report Date:</strong> $ReportDate</p>
            <p><strong>Recipient:</strong> $ContactName ($ContactEmail)</p>
        </div>
        <div class="summary">
            <p><strong>Summary:</strong> $OriginalBody</p>
        </div>
        <div class="content-section">
            <h3>$ResourceType Details</h3>
            <p><strong>Total items found:</strong> <span class="highlight">$ResourceCount</span></p>
            $htmlTable
        </div>
        <div class="action-required">
            <h4>Action Required</h4>
            <ul>
                <li>Review each item listed above</li>
                <li>Take necessary corrective actions</li>
                <li>Contact Cloud Operations team if you need assistance</li>
            </ul>
        </div>
        <div class="footer">
            <p><em>Automated report generated on $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss UTC')</em></p>
            <p><em>You are receiving this because you are listed as the contact for these resources.</em></p>
        </div>
    </div>
</body>
</html>
"@
}

# Authenticate to Azure using managed identity
Write-Output "Connecting to Azure with managed identity..."
try {
    Connect-AzAccount -Identity -AccountId $ManagedIdentityId | Out-Null
    Write-Output "Connected to Azure"
}
catch {
    Write-Output "Failed to connect: $($_.Exception.Message)"
    throw
}

# Acquire Microsoft Graph access token for sending emails
Write-Output "Acquiring Microsoft Graph access token..."
$accessToken = $null
try {
    # Use IMDS endpoint to get token via managed identity
    $resourceUri = "https://graph.microsoft.com/"
    $tokenAuthUri = $env:IDENTITY_ENDPOINT + "?resource=$resourceUri&api-version=2019-08-01&client_id=$ManagedIdentityId"
    $headers = @{"X-IDENTITY-HEADER"=$env:IDENTITY_HEADER}
    
    $tokenResponse = Invoke-RestMethod -Method Get -Headers $headers -Uri $tokenAuthUri -TimeoutSec 30
    $accessToken = $tokenResponse.access_token
    Write-Output "Got access token"
}
catch {
    Write-Output "Failed to get token: $($_.Exception.Message)"
    throw
}

# Track email send results for each recipient
$emailResults = @()
$successCount = 0
$failureCount = 0

# Send email to each recipient individually
foreach ($recipient in $recipientsList) {
    $recipient = $recipient.Trim()
    
    if ([string]::IsNullOrEmpty($recipient)) {
        continue
    }
    
    # Validate email format before attempting to send
    if (-not (Test-EmailAddress -Email $recipient)) {
        Write-Output "Invalid email format: $recipient"
        $failureCount++
        $emailResults += @{
            success = $false
            recipient = $recipient
            error = "Invalid email format"
            timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC"
        }
        continue
    }
    
    Write-Output "Processing recipient: $recipient"
    
    # Start with default subject and body
    $emailBody = $Body
    $emailSubject = $Subject
    
    # If metadata is provided, create a formatted HTML email with embedded data table
    if (-not [string]::IsNullOrEmpty($AdditionalMetadata)) {
        try {
            $metadataObj = $AdditionalMetadata | ConvertFrom-Json
            
            # Extract contact-specific data from the report metadata
            if ($metadataObj.reportData) {
                $contactData = Get-ContactDataFromJson -JsonData $metadataObj.reportData -ContactEmail $recipient -ResourceTypeName $ResourceType
                
                if ($contactData -and $contactData.ResourceData) {
                    Write-Output "  Creating formatted email for $($contactData.ResourceCount) $($contactData.ResourceType)"
                    
                    # Generate HTML email with embedded resource table
                    $emailBody = New-FormattedEmailBody `
                        -ContactEmail $recipient `
                        -ContactName $contactData.ContactName `
                        -ResourceData $contactData.ResourceData `
                        -ResourceType $contactData.ResourceType `
                        -ResourceCount $contactData.ResourceCount `
                        -ReportDate $contactData.ReportDate `
                        -ReportType $ReportType `
                        -OriginalBody $Body
                    
                    # Update subject line with contact-specific resource count if different
                    if ($metadataObj.resourceCount -and $metadataObj.resourceCount -ne $contactData.ResourceCount) {
                        $emailSubject = $emailSubject -replace "\d+", $contactData.ResourceCount
                    }
                }
            }
        }
        catch {
            Write-Output "  Warning: Could not parse metadata, using plain email"
        }
    }
    
    Write-Output "Sending email to: $recipient"
    
    try {
        # Construct the email message structure for Microsoft Graph
        $message = @{
            subject = $emailSubject
            body = @{
                contentType = "HTML"
                content = $emailBody
            }
            toRecipients = @(
                @{
                    emailAddress = @{
                        address = $recipient
                    }
                }
            )
        }
        
        # Include CC recipients if specified
        if ($ccRecipientsList -and $ccRecipientsList.Count -gt 0) {
            $message.ccRecipients = @()
            foreach ($ccRecip in $ccRecipientsList) {
                $ccRecip = $ccRecip.Trim()
                if (-not [string]::IsNullOrEmpty($ccRecip) -and (Test-EmailAddress -Email $ccRecip)) {
                    $message.ccRecipients += @{
                        emailAddress = @{
                            address = $ccRecip
                        }
                    }
                }
            }
        }
        
        # Attach CSV file if provided (base64 encoded)
        if (-not [string]::IsNullOrEmpty($AttachmentContent) -and -not [string]::IsNullOrEmpty($AttachmentName)) {
            Write-Output "  Adding attachment: $AttachmentName"
            $message.attachments = @(
                @{
                    "@odata.type" = "#microsoft.graph.fileAttachment"
                    name = $AttachmentName
                    contentType = "text/csv"
                    contentBytes = $AttachmentContent
                }
            )
        }
        
        $requestBody = @{
            message = $message
            saveToSentItems = $true
        } | ConvertTo-Json -Depth 10
        
        # Send email via Microsoft Graph API
        $headers = @{
            "Authorization" = "Bearer $accessToken"
            "Content-Type" = "application/json"
        }
        
        $uri = "https://graph.microsoft.com/v1.0/users/$SenderEmail/sendMail"
        
        $response = Invoke-RestMethod -Uri $uri -Method POST -Headers $headers -Body $requestBody -TimeoutSec 60
        
        Write-Output "✓ Email sent successfully to $recipient"
        $successCount++
        
        $emailResults += @{
            success = $true
            recipient = $recipient
            timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC"
        }
    }
    catch {
        Write-Output "✗ Failed to send to $recipient : $($_.Exception.Message)"
        $failureCount++
        
        $emailResults += @{
            success = $false
            recipient = $recipient
            error = $_.Exception.Message
            timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC"
        }
    }
    
    # Brief delay between emails to avoid rate limiting
    if ($recipientsList.Count -gt 1) {
        Start-Sleep -Milliseconds 500
    }
}

# Output final summary
Write-Output ""
Write-Output "=== EXECUTION SUMMARY ==="
Write-Output "Sender: $SenderEmail"
Write-Output "Total Recipients: $($recipientsList.Count)"
Write-Output "Sent Successfully: $successCount"
Write-Output "Failed: $failureCount"
Write-Output "Completed: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss UTC')"

return @{
    Success = ($failureCount -eq 0)
    EmailsSent = $successCount
    EmailsFailed = $failureCount
    DetailedResults = $emailResults
}

# Local-Send-UniversalReportEmail.ps1
# LOCAL TESTING VERSION: Universal email sender that simulates email functionality
# Parses JSON report data and creates formatted emails for validation

param(
    [Parameter(Mandatory=$true)]
    [string[]]$Recipients,
    
    [Parameter(Mandatory=$true)]
    [string]$Subject,
    
    [Parameter(Mandatory=$true)]
    [string]$Body,
    
    [Parameter(Mandatory=$false)]
    [string]$AttachmentPath = "",
    
    [Parameter(Mandatory=$false)]
    [string]$AttachmentName = "",
    
    [Parameter(Mandatory=$false)]
    [string]$ReportType = "General Report",
    
    [Parameter(Mandatory=$false)]
    [hashtable]$AdditionalMetadata = @{},
    
    [Parameter(Mandatory=$false)]
    [string]$ResourceType = "",
    
    [Parameter(Mandatory=$false)]
    [switch]$TestMode = $true,
    
    [Parameter(Mandatory=$false)]
    [string]$OutputDirectory = "."
)

# Initialize
$ErrorActionPreference = "Continue"
$logOutput = New-Object System.Text.StringBuilder
$emailResults = @()

# Function to log messages
function Write-LogMessage {
    param(
        [string]$Message,
        [string]$Level = "INFO"
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logEntry = "[$timestamp] [$Level] $Message"
    $logOutput.AppendLine($logEntry) | Out-Null
    
    switch ($Level) {
        "ERROR" { Write-Host $logEntry -ForegroundColor Red }
        "WARNING" { Write-Host $logEntry -ForegroundColor Yellow }
        "SUCCESS" { Write-Host $logEntry -ForegroundColor Green }
        default { Write-Host $logEntry -ForegroundColor Cyan }
    }
}

# Function to validate email addresses
function Test-EmailAddress {
    param([string]$Email)
    
    try {
        $emailRegex = '^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$'
        return $Email -match $emailRegex
    }
    catch {
        return $false
    }
}

# Function to create HTML table from data
function ConvertTo-HtmlTable {
    param(
        [array]$Data,
        [string]$TableClass = "report-table"
    )
    
    if ($Data.Count -eq 0) {
        return "<p>No data available.</p>"
    }
    
    $html = "<table class='$TableClass' border='1' style='border-collapse: collapse; width: 100%; font-family: Arial, sans-serif;'>"
    
    # Header row
    $html += "<tr style='background-color: #f2f2f2; font-weight: bold;'>"
    $properties = $Data[0].PSObject.Properties.Name
    foreach ($prop in $properties) {
        $displayName = $prop -replace "([a-z])([A-Z])", '$1 $2'  # Add spaces to camelCase
        $html += "<th style='padding: 8px; text-align: left; border: 1px solid #ddd;'>$displayName</th>"
    }
    $html += "</tr>"
    
    # Data rows
    foreach ($item in $Data) {
        $html += "<tr>"
        foreach ($prop in $properties) {
            $value = $item.$prop
            if ([string]::IsNullOrEmpty($value)) { $value = "N/A" }
            $html += "<td style='padding: 8px; border: 1px solid #ddd;'>$value</td>"
        }
        $html += "</tr>"
    }
    
    $html += "</table>"
    return $html
}

# Function to parse JSON report data and extract contact-specific data
function Get-ContactDataFromJson {
    param(
        [string]$JsonData,
        [string]$ContactEmail,
        [string]$ResourceTypeName = ""
    )
    
    try {
        $reportData = $JsonData | ConvertFrom-Json
        
        # Look for the contact in the contacts section
        if ($reportData.contacts -and $reportData.contacts.PSObject.Properties[$ContactEmail]) {
            $contactData = $reportData.contacts.$ContactEmail
            
            # Find the resource data - look for any array property (excluding 'name')
            $resourceData = $null
            $detectedResourceType = "Resources"
            
            foreach ($prop in $contactData.PSObject.Properties) {
                if ($prop.Name -ne "name" -and $prop.Value -is [array] -and $prop.Value.Count -gt 0) {
                    $resourceData = $prop.Value
                    # Use the provided ResourceType parameter, or fall back to property name conversion
                    $detectedResourceType = if (-not [string]::IsNullOrEmpty($ResourceTypeName)) { 
                        $ResourceTypeName 
                    } else { 
                        ($prop.Name -replace "([a-z])([A-Z])", '$1 $2').Trim()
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
                ReportDateTime = $reportData.reportDateTime
            }
        }
        else {
            Write-LogMessage "Contact $ContactEmail not found in JSON data" -Level "WARNING"
            return $null
        }
    }
    catch {
        Write-LogMessage "Failed to parse JSON data: $($_.Exception.Message)" -Level "ERROR"
        return $null
    }
}

# Function to create formatted email body based on report type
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
    
    # Create HTML table for the resources
    $htmlTable = ConvertTo-HtmlTable -Data $ResourceData
    
    # Create formatted email body
    $formattedBody = @"
<html>
<head>
    <style>
        body { font-family: Arial, sans-serif; margin: 20px; line-height: 1.6; }
        .header { background-color: #f8f9fa; padding: 15px; border-left: 4px solid #007bff; margin-bottom: 20px; }
        .summary { background-color: #fff3cd; padding: 10px; border: 1px solid #ffeaa7; border-radius: 4px; margin-bottom: 20px; }
        .action-required { background-color: #f8d7da; padding: 10px; border: 1px solid #f5c6cb; border-radius: 4px; margin-top: 20px; }
        .report-table { margin: 20px 0; }
        .footer { margin-top: 30px; padding-top: 20px; border-top: 1px solid #dee2e6; font-size: 12px; color: #6c757d; }
        th { background-color: #f2f2f2 !important; }
        tr:nth-child(even) { background-color: #f9f9f9; }
        .test-mode { background-color: #d1ecf1; padding: 10px; border: 1px solid #bee5eb; border-radius: 4px; margin-bottom: 20px; color: #0c5460; }
    </style>
</head>
<body>
    <div class="test-mode">
        <strong>🧪 LOCAL TESTING MODE</strong><br>
        This email was generated in local testing mode and would normally be sent to: $ContactEmail
    </div>

    <div class="header">
        <h2>$ReportType</h2>
        <p><strong>Report Date:</strong> $ReportDate</p>
        <p><strong>Contact:</strong> $ContactEmail</p>
    </div>
    
    <div class="summary">
        <p><strong>Summary:</strong> $OriginalBody</p>
    </div>

    <h3>$ResourceType Details ($ResourceCount found):</h3>
    $htmlTable

    <div class="action-required">
        <h4>Action Required:</h4>
        <ul>
            <li>Review each resource to ensure it is still needed and properly configured</li>
            <li>Contact the Cloud Operations team if you have questions or need assistance</li>
        </ul>
    </div>

    <div class="footer">
        <p>If you have any questions or need assistance, please contact the Cloud Operations team.</p>
        <p><em>This is an automated report generated on $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') UTC</em></p>
        <p><em>You are receiving this email because you are listed as the contact for these resources.</em></p>
    </div>
</body>
</html>
"@
    
    return $formattedBody
}

# Function to simulate email sending
function Send-LocalTestEmail {
    param(
        [string]$Recipient,
        [string]$Subject,
        [string]$Body,
        [string]$AttachmentPath = "",
        [string]$AttachmentName = "",
        [hashtable]$Metadata = @{}
    )
    
    try {
        Write-LogMessage "Simulating email to: $Recipient"
        
        # Validate recipient email
        if (-not (Test-EmailAddress -Email $Recipient)) {
            throw "Invalid email address format: $Recipient"
        }
        
        # Display email details for validation
        Write-LogMessage "=== EMAIL SIMULATION ==="
        Write-LogMessage "TO: $Recipient"
        Write-LogMessage "SUBJECT: $Subject"
        Write-LogMessage "BODY LENGTH: $($Body.Length) characters"
        Write-LogMessage "REPORT TYPE: $ReportType"
        
        # Show attachment info if provided
        if (-not [string]::IsNullOrEmpty($AttachmentPath) -and (Test-Path $AttachmentPath)) {
            $attachmentSize = (Get-Item $AttachmentPath).Length
            $attachmentDisplayName = if ([string]::IsNullOrEmpty($AttachmentName)) { Split-Path $AttachmentPath -Leaf } else { $AttachmentName }
            Write-LogMessage "ATTACHMENT: $attachmentDisplayName ($attachmentSize bytes)"
        }
        elseif (-not [string]::IsNullOrEmpty($AttachmentPath)) {
            Write-LogMessage "WARNING: Attachment path specified but file not found: $AttachmentPath" -Level "WARNING"
        }
        
        if ($Metadata.Count -gt 0) {
            Write-LogMessage "METADATA: Resource Count = $($Metadata.resourceCount)"
        }
        
        Write-LogMessage "=== END EMAIL SIMULATION ==="
        
        # Return success
        return @{
            success = $true
            recipient = $Recipient
            messageId = "local-test-$(New-Guid)"
            timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC"
        }
    }
    catch {
        Write-LogMessage "Failed to simulate email to $Recipient : $($_.Exception.Message)" -Level "ERROR"
        return @{
            success = $false
            recipient = $Recipient
            error = $_.Exception.Message
            timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC"
        }
    }
}

# Main execution
Write-LogMessage "=== LOCAL UNIVERSAL EMAIL SENDER STARTING ===" -Level "SUCCESS"
Write-LogMessage "Report Type: $ReportType"
Write-LogMessage "Recipients: $($Recipients -join ', ')"
Write-LogMessage "Subject: $Subject"
Write-LogMessage "Test Mode: $TestMode"
Write-LogMessage "Output Directory: $OutputDirectory"

# Validate inputs
if ($Recipients.Count -eq 0) {
    Write-LogMessage "No recipients specified" -Level "ERROR"
    return @{
        Success = $false
        Error = "At least one recipient must be specified"
    }
}

if ([string]::IsNullOrEmpty($Subject.Trim())) {
    Write-LogMessage "Subject is empty" -Level "ERROR"
    return @{
        Success = $false
        Error = "Subject cannot be empty"
    }
}

if ([string]::IsNullOrEmpty($Body.Trim())) {
    Write-LogMessage "Body is empty" -Level "ERROR"
    return @{
        Success = $false
        Error = "Body cannot be empty"
    }
}


# Process each recipient
$successCount = 0
$failureCount = 0

foreach ($recipient in $Recipients) {
    $recipient = $recipient.Trim()
    
    if ([string]::IsNullOrEmpty($recipient)) {
        Write-LogMessage "Skipping empty recipient" -Level "WARNING"
        continue
    }
    
    Write-LogMessage "Processing recipient: $recipient"
    
    try {
        $emailBody = $Body
        $emailSubject = $Subject
        
        # If we have JSON report data, parse it and create formatted content
        if ($AdditionalMetadata.reportData) {
            Write-LogMessage "Parsing JSON report data for contact: $recipient"
            
            $contactData = Get-ContactDataFromJson -JsonData $AdditionalMetadata.reportData -ContactEmail $recipient -ResourceTypeName $ResourceType
            
            if ($contactData -and $contactData.ResourceData) {
                Write-LogMessage "Found $($contactData.ResourceCount) $($contactData.ResourceType) for $recipient" -Level "SUCCESS"
                
                # Create formatted email body with the contact's specific data
                $emailBody = New-FormattedEmailBody -ContactEmail $recipient -ContactName $contactData.ContactName -ResourceData $contactData.ResourceData -ResourceType $contactData.ResourceType -ResourceCount $contactData.ResourceCount -ReportDate $contactData.ReportDate -ReportType $ReportType -OriginalBody $Body
                
                # Update subject with actual count if different from metadata
                if ($AdditionalMetadata.resourceCount -ne $contactData.ResourceCount) {
                    $emailSubject = $emailSubject -replace "\d+", $contactData.ResourceCount
                }
            }
            else {
                Write-LogMessage "No data found for contact $recipient in JSON report" -Level "WARNING"
            }
        }
        
        $result = Send-LocalTestEmail -Recipient $recipient -Subject $emailSubject -Body $emailBody -AttachmentPath $AttachmentPath -AttachmentName $AttachmentName -Metadata $AdditionalMetadata
        
        $emailResults += $result
        
        if ($result.success) {
            $successCount++
            Write-LogMessage "Email simulation completed successfully for $recipient" -Level "SUCCESS"
        }
        else {
            $failureCount++
            Write-LogMessage "Failed to simulate email for $recipient : $($result.error)" -Level "ERROR"
        }
    }
    catch {
        $failureCount++
        $errorResult = @{
            success = $false
            recipient = $recipient
            error = $_.Exception.Message
            timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC"
        }
        $emailResults += $errorResult
        Write-LogMessage "Exception simulating email for $recipient : $($_.Exception.Message)" -Level "ERROR"
    }
    
    # Small delay between emails
    if ($Recipients.Count -gt 1) {
        Start-Sleep -Milliseconds 200
    }
}

# Generate execution summary
Write-LogMessage ""
Write-LogMessage "=== EXECUTION SUMMARY ===" -Level "SUCCESS"
Write-LogMessage "Report Type: $ReportType"
Write-LogMessage "Total Recipients: $($Recipients.Count)"
Write-LogMessage "Emails Simulated Successfully: $successCount"
Write-LogMessage "Emails Failed: $failureCount"
Write-LogMessage "Success Rate: $(if ($Recipients.Count -gt 0) { [math]::Round(($successCount / $Recipients.Count) * 100, 2) } else { 0 })%"
Write-LogMessage "Execution completed at: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') UTC"

# Output detailed results for monitoring and debugging
$summaryResults = @{
    Success = ($failureCount -eq 0)
    ReportType = $ReportType
    TotalRecipients = $Recipients.Count
    EmailsSimulated = $successCount
    EmailsFailed = $failureCount
    SuccessRate = if ($Recipients.Count -gt 0) { [math]::Round(($successCount / $Recipients.Count) * 100, 2) } else { 0 }
    ExecutionTime = Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC"
    DetailedResults = $emailResults
    LogOutput = $logOutput.ToString()
}

# Output logs
Write-Verbose $logOutput.ToString()

# Return summary for calling scripts
return $summaryResults

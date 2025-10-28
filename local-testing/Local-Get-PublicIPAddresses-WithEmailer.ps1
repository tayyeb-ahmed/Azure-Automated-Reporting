# Local-Get-PublicIPAddresses-WithEmailer.ps1
# LOCAL TESTING VERSION: This script generates a report of all public IP addresses across subscriptions
# and calls a local version of the Universal Email Sender to test email functionality

param(
    [Parameter(Mandatory=$false)]
    [string]$OutputPath = ".\public-ip-addresses-report.csv",
    
    [Parameter(Mandatory=$false)]
    [string]$JsonOutputPath = ".\public-ip-addresses-report.json",
    
    [Parameter(Mandatory=$false)]
    [switch]$ShowProgress = $true,
    
    [Parameter(Mandatory=$false)]
    [string]$TenantId = "",
    
    [Parameter(Mandatory=$false)]
    [string[]]$SubscriptionIds = @(),  # Optional: limit to specific subscriptions
    
    [Parameter(Mandatory=$false)]
    [switch]$SkipEmailSending = $false,  # Skip email sending for simple report generation
    
    [Parameter(Mandatory=$false)]
    [string]$LocalEmailerPath = ".\Local-Send-UniversalReportEmail.ps1",  # Path to local emailer script
    
    [Parameter(Mandatory=$false)]
    [switch]$TestMode = $true  # Enable test mode for local testing
)

# Initialize
$ErrorActionPreference = "Continue"
$logOutput = New-Object System.Text.StringBuilder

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
        default { Write-Host $logEntry -ForegroundColor White }
    }
}

Write-LogMessage "=== LOCAL TESTING: Public IP Addresses Report with Email Sender ===" -Level "SUCCESS"
Write-LogMessage "Output CSV: $OutputPath"
Write-LogMessage "Output JSON: $JsonOutputPath"
Write-LogMessage "Local Emailer Path: $LocalEmailerPath"
Write-LogMessage "Test Mode: $TestMode"
Write-LogMessage "Skip Email Sending: $SkipEmailSending"

if ($SubscriptionIds.Count -gt 0) {
    Write-LogMessage "Limited to subscriptions: $($SubscriptionIds -join ', ')"
}
Write-LogMessage ""

# Connect to Azure interactively
Write-LogMessage "Connecting to Azure..." -Level "INFO"
try {
    if ($TenantId) {
        Connect-AzAccount -TenantId $TenantId | Out-Null
    } else {
        Connect-AzAccount | Out-Null
    }
    Write-LogMessage "Successfully connected to Azure" -Level "SUCCESS"
} catch {
    Write-LogMessage "Failed to connect to Azure: $($_.Exception.Message)" -Level "ERROR"
    return @{
        Success = $false
        Error = "Failed to connect to Azure: $($_.Exception.Message)"
    }
}

# Build subscription filter for Resource Graph query if specific subscriptions are provided
$subscriptionFilter = ""
if ($SubscriptionIds.Count -gt 0) {
    $subscriptionFilter = "| where subscriptionId in~ (" + ($SubscriptionIds | ForEach-Object { "'$_'" }) -join ", " + ")"
}

# Query Azure Resource Graph for public IP addresses
Write-LogMessage "Querying Azure Resource Graph for public IP addresses..."

$query = @"
resources 
| where type == "microsoft.network/publicipaddresses" 
$subscriptionFilter
| extend PublicIPName = name 
| extend PublicIP = properties.ipAddress 
| extend AllocationMethod = properties.publicIPAllocationMethod 
| extend ApplicationTag = tags.application 
| extend ContactInfoTag = tags["contact-info"] 
| join kind=leftouter ( 
    resourcecontainers 
    | where type == 'microsoft.resources/subscriptions' 
    | project subscriptionId, subscriptionName = name 
) on subscriptionId 
| project subscriptionName, subscriptionId, PublicIPName, PublicIP, resourceGroup, location, AllocationMethod, ApplicationTag, ContactInfoTag 
| order by subscriptionId asc, PublicIPName asc
"@

try {
    $results = Search-AzGraph -Query $query -First 1000
    Write-LogMessage "Found $($results.Count) public IP addresses" -Level "SUCCESS"
}
catch {
    Write-LogMessage "Error querying Resource Graph: $($_.Exception.Message)" -Level "ERROR"
    return @{
        Success = $false
        Error = "Failed to query Azure Resource Graph: $($_.Exception.Message)"
    }
}

# Store all results for archival
$allResults = @()
$ownerGroups = @{}

foreach ($ip in $results) {
    if ($ShowProgress) {
        Write-LogMessage "Processing Public IP: $($ip.PublicIPName) in $($ip.subscriptionName)"
    }
    
    # Create result object for archival
    $result = [PSCustomObject]@{
        SubscriptionName = $ip.subscriptionName
        SubscriptionId = $ip.subscriptionId
        PublicIPName = $ip.PublicIPName
        PublicIP = if ($ip.PublicIP) { $ip.PublicIP } else { "Not Assigned" }
        ResourceGroup = $ip.resourceGroup
        Location = $ip.location
        AllocationMethod = $ip.AllocationMethod
        ApplicationTag = if ($ip.ApplicationTag) { $ip.ApplicationTag } else { "Not Specified" }
        ContactInfo = if ($ip.ContactInfoTag) { $ip.ContactInfoTag } else { "test@testemail.com" }
    }
    
    $allResults += $result
    
    # Group by contact for individual emails
    $contactEmail = if ($ip.ContactInfoTag) { $ip.ContactInfoTag.ToLower() } else { "test@testemail.com" }
    
    if (-not $ownerGroups.ContainsKey($contactEmail)) {
        $ownerGroups[$contactEmail] = @{
            name = if ($contactEmail -eq "test@testemail.com") { "Cloud Operations" } else { $contactEmail.Split('@')[0] }
            publicIPs = @()
        }
    }
    
    $ownerGroups[$contactEmail].publicIPs += @{
        SubscriptionName = $ip.subscriptionName
        PublicIPName = $ip.PublicIPName
        PublicIP = if ($ip.PublicIP) { $ip.PublicIP } else { "Not Assigned" }
        ResourceGroup = $ip.resourceGroup
        Location = $ip.location
        AllocationMethod = $ip.AllocationMethod
        Application = if ($ip.ApplicationTag) { $ip.ApplicationTag } else { "Not Specified" }
    }
}

# Generate and save CSV report
if ($allResults.Count -gt 0) {
    try {
        $allResults | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
        Write-LogMessage "CSV report saved to: $OutputPath" -Level "SUCCESS"
    }
    catch {
        Write-LogMessage "Failed to save CSV report: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Create JSON structure for email processing
$currentDate = Get-Date -Format "yyyy-MM-dd"
$jsonOutput = @{
    reportDate = $currentDate
    reportDateTime = (Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC")
    reportType = "Public IP Address Report"
    totalPublicIPs = $allResults.Count
    totalUniqueContacts = $ownerGroups.Count
    contacts = $ownerGroups
}

# Convert to JSON and save
$jsonData = $jsonOutput | ConvertTo-Json -Depth 10

try {
    $jsonData | Out-File -FilePath $JsonOutputPath -Encoding UTF8
    Write-LogMessage "JSON report saved to: $JsonOutputPath" -Level "SUCCESS"
}
catch {
    Write-LogMessage "Failed to save JSON report: $($_.Exception.Message)" -Level "ERROR"
}

# Display summary
Write-LogMessage ""
Write-LogMessage "=== RESULTS SUMMARY ===" -Level "SUCCESS"
Write-LogMessage "Total public IP addresses: $($allResults.Count)"
Write-LogMessage "Total unique contacts: $($ownerGroups.Count)"

# Display contact summary
Write-LogMessage ""
Write-LogMessage "=== CONTACT SUMMARY ===" -Level "SUCCESS"
foreach ($email in $ownerGroups.Keys) {
    $contactData = $ownerGroups[$email]
    Write-LogMessage "$($contactData.name) ($email): $($contactData.publicIPs.Count) public IP(s)"
}

# Call Local Universal Email Sender for each contact (if not skipped)
$emailJobs = @()

if (-not $SkipEmailSending) {
    Write-LogMessage ""
    Write-LogMessage "=== CALLING LOCAL UNIVERSAL EMAIL SENDER ===" -Level "SUCCESS"
    
    # Check if local emailer script exists
    if (-not (Test-Path $LocalEmailerPath)) {
        Write-LogMessage "Local emailer script not found at: $LocalEmailerPath" -Level "ERROR"
        Write-LogMessage "Skipping email sending. Please ensure the Local-Send-UniversalReportEmail.ps1 script exists." -Level "WARNING"
    }
    else {
        foreach ($email in $ownerGroups.Keys) {
            $ownerData = $ownerGroups[$email]
            
            Write-LogMessage "Calling Local Universal Email Sender for: $email with $($ownerData.publicIPs.Count) public IPs"
            
            # Prepare parameters for the Local Universal Email Sender
            $subject = "Public IP Address Report - $currentDate - $($ownerData.publicIPs.Count) IP(s) Found"
            $body = "You are listed as the contact for $($ownerData.publicIPs.Count) public IP address(es) in Azure. Please review the attached details."
            
            try {
                # Prepare parameters hashtable
                $emailerParams = @{
                    Recipients = @($email)
                    Subject = $subject
                    Body = $body
                    ReportType = "Public IP Address Report"
                    ResourceType = "Public IP Addresses"
                    AdditionalMetadata = @{
                        reportData = $jsonData
                        contactEmail = $email
                        resourceCount = $ownerData.publicIPs.Count
                    }
                    TestMode = $TestMode
                    OutputDirectory = (Split-Path $OutputPath -Parent)
                }
                
                # Call the local emailer script
                Write-LogMessage "Executing: & '$LocalEmailerPath' with parameters for $email"
                
                $emailResult = & $LocalEmailerPath @emailerParams
                
                if ($emailResult -and $emailResult.Success) {
                    Write-LogMessage "Local Universal Email Sender completed successfully for $email" -Level "SUCCESS"
                    $emailJobs += @{
                        success = $true
                        recipients = @($email)
                        resourceCount = $ownerData.publicIPs.Count
                        result = $emailResult
                    }
                }
                else {
                    $errorMsg = if ($emailResult -and $emailResult.Error) { $emailResult.Error } else { "Unknown error" }
                    Write-LogMessage "Local Universal Email Sender failed for $email : $errorMsg" -Level "ERROR"
                    $emailJobs += @{
                        success = $false
                        error = $errorMsg
                        recipients = @($email)
                        resourceCount = $ownerData.publicIPs.Count
                    }
                }
            }
            catch {
                Write-LogMessage "Failed to call Local Universal Email Sender for $email : $($_.Exception.Message)" -Level "ERROR"
                $emailJobs += @{
                    success = $false
                    error = $_.Exception.Message
                    recipients = @($email)
                    resourceCount = $ownerData.publicIPs.Count
                }
            }
            
            # Small delay between calls
            Start-Sleep -Milliseconds 500
        }
    }
}
else {
    Write-LogMessage "Email sending skipped as requested" -Level "WARNING"
}

# Summary
$successfulJobs = ($emailJobs | Where-Object { $_.success -eq $true }).Count
$failedJobs = ($emailJobs | Where-Object { $_.success -eq $false }).Count

Write-LogMessage ""
Write-LogMessage "=== EXECUTION SUMMARY ===" -Level "SUCCESS"
Write-LogMessage "Total public IPs found: $($allResults.Count)"
Write-LogMessage "Total unique contacts: $($ownerGroups.Count)"

if (-not $SkipEmailSending) {
    Write-LogMessage "Email jobs completed successfully: $successfulJobs"
    Write-LogMessage "Email jobs failed: $failedJobs"
}

Write-LogMessage "Script completed at: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') UTC"

# Display Public IPs by status
Write-LogMessage ""
Write-LogMessage "=== PUBLIC IP ADDRESSES FOUND ===" -Level "SUCCESS"
$assignedCount = 0
$unassignedCount = 0

foreach ($ip in $allResults) {
    $status = if ($ip.PublicIP -eq "Not Assigned") { 
        $unassignedCount++
        "Not Assigned" 
    } else { 
        $assignedCount++
        "✓ Assigned ($($ip.PublicIP))" 
    }
    
    $level = if ($ip.PublicIP -eq "Not Assigned") { "WARNING" } else { "SUCCESS" }
    Write-LogMessage "$($ip.PublicIPName) ($($ip.SubscriptionName)) - $status" -Level $level
}

Write-LogMessage ""
Write-LogMessage "=== IP ASSIGNMENT SUMMARY ===" -Level "SUCCESS"
Write-LogMessage "Assigned IPs: $assignedCount" -Level "SUCCESS"
if ($unassignedCount -gt 0) {
    Write-LogMessage "Unassigned IPs: $unassignedCount" -Level "WARNING"
    Write-LogMessage "💡 Consider reviewing unassigned public IPs for potential cost savings" -Level "WARNING"
} else {
    Write-LogMessage "Unassigned IPs: $unassignedCount" -Level "SUCCESS"
}

# Output logs
Write-Verbose $logOutput.ToString()

# Return summary for monitoring
return @{
    Success = ($failedJobs -eq 0)
    TotalPublicIPs = $allResults.Count
    TotalContacts = $ownerGroups.Count
    EmailJobsStarted = $successfulJobs
    EmailJobsFailed = $failedJobs
    EmailJobs = $emailJobs
    OutputFiles = @{
        CSV = $OutputPath
        JSON = $JsonOutputPath
    }
}

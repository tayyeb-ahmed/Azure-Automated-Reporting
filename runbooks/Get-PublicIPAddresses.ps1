# Get-PublicIPAddresses.ps1
# Generates a comprehensive report of all public IP addresses across Azure subscriptions
# Sends consolidated report to specified recipients via Send-UniversalReportEmail
# Includes both assigned and unassigned public IPs

param(
    [Parameter(Mandatory=$false)]
    [string]$ManagedIdentityId,
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationAccountName,
    
    [Parameter(Mandatory=$false)]
    [string]$ResourceGroupName,
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationSubscriptionId,
    
    [Parameter(Mandatory=$false)]
    [string[]]$Recipients,
    
    [Parameter(Mandatory=$false)]
    [string]$CcRecipients
)

# Load configuration from Automation Variables
# Infrastructure parameters use global names, runbook-specific ones use prefixed names
if ([string]::IsNullOrEmpty($ManagedIdentityId)) {
    $ManagedIdentityId = Get-AutomationVariable -Name 'ManagedIdentityId'
}
if ([string]::IsNullOrEmpty($AutomationAccountName)) {
    $AutomationAccountName = Get-AutomationVariable -Name 'AutomationAccountName'
}
if ([string]::IsNullOrEmpty($ResourceGroupName)) {
    $ResourceGroupName = Get-AutomationVariable -Name 'ResourceGroupName'
}
if ([string]::IsNullOrEmpty($AutomationSubscriptionId)) {
    $AutomationSubscriptionId = Get-AutomationVariable -Name 'AutomationSubscriptionId'
}
# Runbook-specific parameters use runbook-prefixed variable names (e.g., "RunbookName_ParameterName")
if ([string]::IsNullOrEmpty($Recipients)) {
    $Recipients = Get-AutomationVariable -Name "Get-PublicIPAddresses_Recipients"
}
if ([string]::IsNullOrEmpty($CcRecipients)) {
    $CcRecipients = Get-AutomationVariable -Name "Get-PublicIPAddresses_CcRecipients"
}

# Initialize logging
$ErrorActionPreference = "Continue"
$logOutput = New-Object System.Text.StringBuilder

# Logs messages with timestamps to both console and a string builder
function Write-LogMessage {
    param(
        [string]$Message,
        [string]$Level = "INFO"
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logEntry = "[$timestamp] [$Level] $Message"
    $logOutput.AppendLine($logEntry) | Out-Null
    
    switch ($Level) {
        "ERROR" { Write-Error $logEntry }
        "WARNING" { Write-Warning $logEntry }
        "VERBOSE" { Write-Verbose $logEntry }
        default { Write-Output $logEntry }
    }
}

# Main execution starts here
# Authenticate to Azure using the automation account's managed identity
$logOutput.AppendLine("Connecting to Azure with managed identity") | Out-Null
if ([string]::IsNullOrEmpty($ManagedIdentityId)) {
    Connect-AzAccount -Identity | Out-Null
} else {
    Connect-AzAccount -Identity -AccountId $ManagedIdentityId | Out-Null
}

# Set Azure context to the automation account subscription as a default starting point
Write-LogMessage "Setting context to automation account subscription: $AutomationSubscriptionId"
try {
    Set-AzContext -SubscriptionId $AutomationSubscriptionId | Out-Null
    $currentContext = Get-AzContext
    Write-LogMessage "Successfully set context to: $($currentContext.Subscription.Name)"
}
catch {
    Write-LogMessage "Failed to set automation subscription context: $($_.Exception.Message)" -Level "ERROR"
}

# Query public IP addresses across all subscriptions using Az cmdlets
Write-LogMessage "Getting public IP addresses from all subscriptions"

$results = @()

try {
    # Retrieve all subscriptions accessible to the managed identity
    $subscriptions = Get-AzSubscription
    Write-LogMessage "Found $($subscriptions.Count) subscriptions to process"
    
    # Iterate through each subscription to find public IP addresses
    foreach ($subscription in $subscriptions) {
        Write-LogMessage "Processing subscription: $($subscription.Name)"
        
        try {
            # Switch context to the target subscription
            Set-AzContext -SubscriptionId $subscription.Id | Out-Null
            
            # Retrieve all public IP addresses in this subscription
            $publicIPs = Get-AzPublicIpAddress
            
            foreach ($ip in $publicIPs) {
                $result = [PSCustomObject]@{
                    subscriptionName = $subscription.Name
                    subscriptionId = $subscription.Id
                    PublicIPName = $ip.Name
                    PublicIP = if ($ip.IpAddress -and $ip.IpAddress -ne "Not Assigned") { $ip.IpAddress } else { "Not Assigned" }
                    resourceGroup = $ip.ResourceGroupName
                    location = $ip.Location
                    AllocationMethod = $ip.PublicIpAllocationMethod
                    ApplicationTag = if ($ip.Tag -and $ip.Tag.ContainsKey("application")) { $ip.Tag["application"] } else { $null }
                    ContactInfoTag = if ($ip.Tag -and $ip.Tag.ContainsKey("contact-info")) { $ip.Tag["contact-info"] } else { $null }
                }
                $results += $result
            }
            
            Write-LogMessage "Found $($publicIPs.Count) public IPs in subscription $($subscription.Name)"
        }
        catch {
            Write-LogMessage "Error processing subscription $($subscription.Name): $($_.Exception.Message)" -Level "WARNING"
        }
    }
    
    Write-LogMessage "Total public IP addresses found: $($results.Count)"
}
catch {
    Write-LogMessage "Error getting public IP addresses: $($_.Exception.Message)" -Level "ERROR"
    return @{
        Success = $false
        Error = "Failed to get public IP addresses: $($_.Exception.Message)"
    }
}

# Prepare results for email delivery and CSV export
$allResults = @()

# Process each public IP once - used for both CSV and email display
foreach ($ip in $results) {
    $result = [PSCustomObject]@{
        SubscriptionName = $ip.subscriptionName
        SubscriptionId = $ip.subscriptionId
        PublicIPName = $ip.PublicIPName
        PublicIP = if ($ip.PublicIP) { $ip.PublicIP } else { "Not Assigned" }
        ResourceGroup = $ip.resourceGroup
        Location = $ip.location
        AllocationMethod = $ip.AllocationMethod
        Application = if ($ip.ApplicationTag) { $ip.ApplicationTag } else { "Not Specified" }
        ContactInfo = if ($ip.ContactInfoTag) { $ip.ContactInfoTag } else { "test@testemail.com" }
    }
    
    $allResults += $result
}

# Generate CSV report and encode for email attachment
$blobName = "public-ips-$(Get-Date -Format 'yyyy-MM-dd-HHmmss').csv"
$csvContentBase64 = ""

if ($allResults.Count -gt 0) {
    $csvData = $allResults | ConvertTo-Csv -NoTypeInformation
    $csvContent = $csvData -join [Environment]::NewLine
    
    # Base64 encoding allows CSV to be passed as a string parameter to the email runbook
    $csvBytes = [System.Text.Encoding]::UTF8.GetBytes($csvContent)
    $csvContentBase64 = [System.Convert]::ToBase64String($csvBytes)
}

# Package report metadata and data for the email sender
# This JSON structure is passed in the AdditionalMetadata parameter
$currentDate = Get-Date -Format "yyyy-MM-dd"
$jsonOutput = @{
    reportDate = $currentDate
    reportDateTime = (Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC")
    reportType = "Public IP Address Report"
    totalPublicIPs = $allResults.Count
    publicIPs = $allResults
}

# Serialize to JSON for passing to the email runbook
$jsonData = $jsonOutput | ConvertTo-Json -Depth 10

# Return to automation account subscription context to invoke the email sender runbook
Write-LogMessage "Switching back to automation account subscription for email sender calls"
try {
    Set-AzContext -SubscriptionId $AutomationSubscriptionId | Out-Null
    Write-LogMessage "Successfully switched to automation subscription context"
}
catch {
    Write-LogMessage "Failed to switch to automation subscription: $($_.Exception.Message)" -Level "ERROR"
}

# Prepare to invoke the email sender runbook
$emailJobs = @()

# Convert recipient parameters to consistent array format
# Handles both string (from variables) and array input
if ($null -eq $Recipients -or $Recipients.Count -eq 0) {
    Write-LogMessage "No Recipients configured, using default: test@testemail.com" -Level "WARNING"
    $recipientsList = @("test@testemail.com")
} elseif ($Recipients -is [string]) {
    $recipientsList = $Recipients -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }
} else {
    $recipientsList = @($Recipients | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

if ($null -eq $CcRecipients -or $CcRecipients.Count -eq 0) {
    $ccRecipientsList = @()
} elseif ($CcRecipients -is [string]) {
    $ccRecipientsList = $CcRecipients -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }
} else {
    $ccRecipientsList = @($CcRecipients | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

$allRecipients = $recipientsList + $ccRecipientsList

# Start the email sender runbook as a separate job
Write-LogMessage "Starting email job to: $($recipientsList -join ', ') with CC: $($ccRecipientsList -join ', ') ($($allResults.Count) public IPs)"

try {
    # Build parameters for the Send-UniversalReportEmail runbook
    $emailParams = @{
        Recipients = if ($recipientsList.Count -gt 0) { $recipientsList } else { @() }
        CcRecipients = if ($ccRecipientsList.Count -gt 0) { $ccRecipientsList } else { @() }
        Subject = "Public IP Address Report - $currentDate - $($allResults.Count) IP(s) Found"
        Body = "Attached is the latest Azure Public IP Address report.`n`nFile name: $blobName"
        ReportType = "Public IP Address Report"
        ResourceType = "Public IP Addresses"
        ManagedIdentityId = $ManagedIdentityId
        AttachmentContent = $csvContentBase64
        AttachmentName = $blobName
        AdditionalMetadata = (@{
            reportData = $jsonData
            resourceCount = $allResults.Count
        } | ConvertTo-Json -Compress -Depth 10)
    }
    
    # Invoke the Universal Email Sender runbook asynchronously
    $job = Start-AzAutomationRunbook `
        -AutomationAccountName $AutomationAccountName `
        -ResourceGroupName $ResourceGroupName `
        -Name "Send-UniversalReportEmail" `
        -Parameters $emailParams
    
    Write-LogMessage "Email job started: $($job.JobId)"
    
    $emailJobs += @{
        success = $true
        jobId = $job.JobId
        recipients = $allRecipients
        resourceCount = $allResults.Count
    }
}
catch {
    Write-LogMessage "Failed to start email job: $($_.Exception.Message)" -Level "ERROR"
    $emailJobs += @{
        success = $false
        error = $_.Exception.Message
        recipients = $allRecipients
        resourceCount = $allResults.Count
    }
}

# Calculate final statistics for monitoring/logging
$successfulJobs = ($emailJobs | Where-Object { $_.success -eq $true }).Count
$failedJobs = ($emailJobs | Where-Object { $_.success -eq $false }).Count

Write-LogMessage ""
Write-LogMessage "=== EXECUTION SUMMARY ==="
Write-LogMessage "Total public IPs found: $($allResults.Count)"
Write-LogMessage "Email recipients: To: $($recipientsList -join ', '), CC: $($ccRecipientsList -join ', ')"
Write-LogMessage "Email jobs started successfully: $successfulJobs"
Write-LogMessage "Email jobs failed to start: $failedJobs"
Write-LogMessage "Script completed at: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') UTC"

# Write accumulated logs to output streams
Write-Verbose $logOutput.ToString()
Write-Output $logOutput.ToString()

# Return structured result for monitoring and job chaining
return @{
    Success = ($failedJobs -eq 0)
    TotalPublicIPs = $allResults.Count
    Recipients = $allRecipients
    EmailJobsStarted = $successfulJobs
    EmailJobsFailed = $failedJobs
    EmailJobs = $emailJobs
}

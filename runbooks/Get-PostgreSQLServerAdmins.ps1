# Get-PostgreSQLServerAdmins.ps1
# Generates reports of PostgreSQL Flexible servers using EntraID authentication
# Groups resources by contact email and sends individualized emails via Send-UniversalReportEmail
# Only includes servers configured with EntraID authentication

param(
    [Parameter(Mandatory=$false)]
    [string]$ManagedIdentityId,
    
    [Parameter(Mandatory=$false)]
    [string]$StorageAccountName,
    
    [Parameter(Mandatory=$false)]
    [string]$ContainerName = "postgresql-admins",
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationAccountName,
    
    [Parameter(Mandatory=$false)]
    [string]$ResourceGroupName,
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationSubscriptionId
)

# Load configuration from Automation Variables
if ([string]::IsNullOrEmpty($ManagedIdentityId)) {
    $ManagedIdentityId = Get-AutomationVariable -Name 'ManagedIdentityId'
}
if ([string]::IsNullOrEmpty($StorageAccountName)) {
    $StorageAccountName = Get-AutomationVariable -Name 'StorageAccountName'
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
Write-LogMessage "Starting PostgreSQL Server Admins Report Generation"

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

# Retrieve all subscriptions accessible to the managed identity
$tenantId = (Get-AzContext).Tenant.Id
Write-LogMessage "Retrieving subscriptions in tenant $tenantId"
try {
    $subscriptions = Get-AzSubscription -TenantId $tenantId
    Write-LogMessage "Found $($subscriptions.Count) accessible subscriptions"
}
catch {
    Write-LogMessage "Failed to retrieve subscriptions: $($_.Exception.Message)" -Level "ERROR"
    return @{
        Success = $false
        Error = "Failed to retrieve subscriptions: $($_.Exception.Message)"
    }
}

# Prepare results for email distribution
$allResults = @()
$ownerGroups = @{}

# Iterate through each subscription to find PostgreSQL servers
foreach ($subscription in $subscriptions) {
    # Switch context to the target subscription
    Write-LogMessage "Setting context to subscription: $($subscription.Name) ($($subscription.Id))"
    try {
        Set-AzContext -Subscription $subscription.Id | Out-Null
    }
    catch {
        Write-LogMessage "Failed to set context for subscription $($subscription.Name): $($_.Exception.Message)" -Level "WARNING"
        continue
    }
    
    # Query all PostgreSQL Flexible servers in this subscription
    Write-LogMessage "Searching for PostgreSQL servers in $($subscription.Name)"
    try {
        $pgServers = Get-AzResource -ResourceType "Microsoft.DBforPostgreSQL/flexibleServers"
        
        if ($pgServers -and $pgServers.Count -gt 0) {
            Write-LogMessage "Found $($pgServers.Count) PostgreSQL servers"
            
            foreach ($server in $pgServers) {
                Write-LogMessage "Processing server: $($server.Name)"
                
                # Extract application and contact tags for ownership tracking
                $applicationTag = "Not specified"
                $contactInfoTag = ""
                if ($server.Tags) {
                    if ($server.Tags.ContainsKey("application")) {
                        $applicationTag = $server.Tags["application"]
                    }
                    if ($server.Tags.ContainsKey("contact-info")) {
                        $contactInfoTag = $server.Tags["contact-info"]
                    }
                }
                
                # Query EntraID administrator configuration via REST API
                $addToReport = $true
                $administrators = @()
                try {
                    # Use Azure REST API to retrieve EntraID administrators
                    $apiVersion = "2024-11-01-preview"
                    $uri = "https://management.azure.com$($server.ResourceId)/administrators?api-version=$apiVersion"
                    
                    $response = Invoke-AzRestMethod -Uri $uri -Method GET
                    
                    if ($response.StatusCode -eq 200) {
                        $adminList = ($response.Content | ConvertFrom-Json).value
                        
                        if ($adminList.Count -gt 0) {
                            foreach ($admin in $adminList) {
                                $administrators += $admin.properties.principalName
                            }
                        }
                        else {
                            $administrators += "No EntraID administrators found"
                        }
                    }
                    else {
                        # Exclude servers using only PostgreSQL authentication (status 400)
                        if ($response.StatusCode -eq 400) {
                            Write-LogMessage "  Skipping server (status code $($response.StatusCode)) - likely using PostgreSQL authentication only"
                            $addToReport = $false
                        }
                        else {
                            Write-LogMessage "  Unexpected status code $($response.StatusCode) for server $($server.Name)" -Level "WARNING"
                            $addToReport = $false
                        }
                    }
                }
                catch {
                    Write-LogMessage "  Error retrieving administrators: $($_.Exception.Message)" -Level "WARNING"
                    $addToReport = $false
                }
                
                # Include only servers with EntraID authentication in the report
                if ($addToReport) {
                    # Create result object for archival
                    $result = [PSCustomObject]@{
                        SubscriptionId = $subscription.Id
                        SubscriptionName = $subscription.Name
                        ResourceGroup = $server.ResourceGroupName
                        ServerName = $server.Name
                        ResourceId = $server.ResourceId
                        Location = $server.Location
                        Application = $applicationTag
                        Administrators = ($administrators -join '; ')
                        ContactInfo = if ($contactInfoTag) { $contactInfoTag } else { "test@testemail.com" }
                    }
                    
                $allResults += $result
                
                # Parse contact-info tag which may contain multiple emails separated by commas or semicolons
                $contactEmails = if ($contactInfoTag) {
                    $contactInfoTag -split '[,;]' | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ -ne '' }
                } else {
                    @("test@testemail.com")
                }
                
                # Organize servers by contact email for individualized emails
                foreach ($contactEmail in $contactEmails) {
                    if (-not $ownerGroups.ContainsKey($contactEmail)) {
                        $ownerGroups[$contactEmail] = @{
                            name = if ($contactEmail -eq "test@testemail.com") { "Cloud Operations" } else { $contactEmail.Split('@')[0] }
                            servers = @()
                        }
                    }
                    
                    $ownerGroups[$contactEmail].servers += [PSCustomObject]@{
                        SubscriptionName = $subscription.Name
                        ServerName = $server.Name
                        ResourceGroup = $server.ResourceGroupName
                        Location = $server.Location
                        Application = $applicationTag
                        Administrators = ($administrators -join '; ')
                    }
                }
                
                Write-LogMessage "  Added to report: $($administrators -join '; ')"
                }
            }
        } else {
            Write-LogMessage "No PostgreSQL servers found in subscription $($subscription.Name)"
        }
    }
    catch {
        Write-LogMessage "Error retrieving PostgreSQL servers from subscription $($subscription.Name): $($_.Exception.Message)" -Level "WARNING"
    }
}

Write-LogMessage "Found $($allResults.Count) PostgreSQL servers with EntraID authentication"

# Package report metadata for the email sender
$currentDate = Get-Date -Format "yyyy-MM-dd"
$jsonOutput = @{
    reportDate = $currentDate
    reportDateTime = (Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC")
    reportType = "PostgreSQL Server Admins Report"
    totalServers = $allResults.Count
    totalUniqueContacts = $ownerGroups.Count
    contacts = $ownerGroups
}

# Serialize metadata to JSON for passing to the email runbook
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

# Invoke the email sender runbook for each contact group
$emailJobs = @()

# Send individualized emails to each contact with their specific PostgreSQL servers
foreach ($email in $ownerGroups.Keys) {
    $ownerData = $ownerGroups[$email]
    
    Write-LogMessage "Starting email job for: $email ($($ownerData.servers.Count) PostgreSQL servers)"
    
    try {
        $emailParams = @{
            Recipients = @($email)
            Subject = "PostgreSQL Server Admins Report - $currentDate - $($ownerData.servers.Count) Server(s) Found"
            Body = "You are listed as the contact for $($ownerData.servers.Count) PostgreSQL server(s) with EntraID authentication configured. Please review the administrator assignments and take the necessary actions to update as needed."
            ReportType = "PostgreSQL Server Admins Report"
            ResourceType = "PostgreSQL Servers"
            ManagedIdentityId = $ManagedIdentityId
            AdditionalMetadata = (@{
                reportData = $jsonData
                contactEmail = $email
                resourceCount = $ownerData.servers.Count
            } | ConvertTo-Json -Compress -Depth 10)
        }
        
        $job = Start-AzAutomationRunbook `
            -AutomationAccountName $AutomationAccountName `
            -ResourceGroupName $ResourceGroupName `
            -Name "Send-UniversalReportEmail" `
            -Parameters $emailParams
        
        Write-LogMessage "Email job started: $($job.JobId)"
        
        $emailJobs += @{
            success = $true
            jobId = $job.JobId
            recipients = @($email)
            resourceCount = $ownerData.servers.Count
        }
    }
    catch {
        Write-LogMessage "Failed to start email job for $email : $($_.Exception.Message)" -Level "ERROR"
        $emailJobs += @{
            success = $false
            error = $_.Exception.Message
            recipients = @($email)
            resourceCount = $ownerData.servers.Count
        }
    }
    
    # Brief delay between email jobs to avoid overwhelming the email runbook
    Start-Sleep -Milliseconds 500
}

# Send comprehensive report to cloudoperations with ALL PostgreSQL servers
Write-LogMessage "Sending report to test@testemail.com with all PostgreSQL servers"

try {
    # Create full CSV from existing $allResults (reusing existing object)
    $fullCsvData = $allResults | ConvertTo-Csv -NoTypeInformation
    $fullCsvString = $fullCsvData -join [Environment]::NewLine
    $fullCsvBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($fullCsvString))
    $fullCsvName = "PostgreSQL-Servers-Complete-Report-$currentDate.csv"
    
    $cloudOpsEmailParams = @{
        Recipients = @("test@testemail.com")
        Subject = "PostgreSQL Server Admins - Complete Report - $currentDate - $($allResults.Count) Server(s)"
        Body = "Report of all PostgreSQL servers with EntraID authentication configured across all subscriptions. This report includes $($allResults.Count) servers. Detailed server information is attached."
        ReportType = "PostgreSQL Server Admins Report"
        ResourceType = "PostgreSQL Servers"
        ManagedIdentityId = $ManagedIdentityId
        AttachmentContent = $fullCsvBase64
        AttachmentName = $fullCsvName
        AdditionalMetadata = (@{
            reportData = $jsonData
            contactEmail = "test@testemail.com"
            resourceCount = $allResults.Count
            isCompleteReport = $true
        } | ConvertTo-Json -Compress -Depth 10)
    }
    
    $cloudOpsJob = Start-AzAutomationRunbook `
        -AutomationAccountName $AutomationAccountName `
        -ResourceGroupName $ResourceGroupName `
        -Name "Send-UniversalReportEmail" `
        -Parameters $cloudOpsEmailParams
    
    Write-LogMessage "CloudOps email job started: $($cloudOpsJob.JobId)"
    
    $emailJobs += @{
        success = $true
        jobId = $cloudOpsJob.JobId
        recipients = @("test@testemail.com")
        resourceCount = $allResults.Count
        isCompleteReport = $true
    }
}
catch {
    Write-LogMessage "Failed to start CloudOps email job: $($_.Exception.Message)" -Level "ERROR"
    $emailJobs += @{
        success = $false
        error = $_.Exception.Message
        recipients = @("test@testemail.com")
        resourceCount = $allResults.Count
        isCompleteReport = $true
    }
}

# Calculate final statistics for monitoring/logging
$successfulJobs = ($emailJobs | Where-Object { $_.success -eq $true }).Count
$failedJobs = ($emailJobs | Where-Object { $_.success -eq $false }).Count

Write-LogMessage ""
Write-LogMessage "=== EXECUTION SUMMARY ==="
Write-LogMessage "Total PostgreSQL servers found: $($allResults.Count)"
Write-LogMessage "Total unique contacts: $($ownerGroups.Count)"
Write-LogMessage "Email jobs started successfully: $successfulJobs"
Write-LogMessage "Email jobs failed to start: $failedJobs"
Write-LogMessage "Script completed at: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') UTC"

# Write accumulated logs to output streams
Write-Verbose $logOutput.ToString()
Write-Output $logOutput.ToString()

# Return structured result for monitoring and job chaining
return @{
    Success = ($failedJobs -eq 0)
    TotalServers = $allResults.Count
    TotalContacts = $ownerGroups.Count
    EmailJobsStarted = $successfulJobs
    EmailJobsFailed = $failedJobs
    EmailJobs = $emailJobs
}

# Get-AppRegistrationExpiringSecrets.ps1
# Generates reports of app registrations with expiring secrets and certificates
# Checks for secrets expiring in 30, 15, and 1 day(s) and sends separate emails for each threshold
# Excludes already expired secrets
# Sends full report to test@testemail.com

param(
    [Parameter(Mandatory=$false)]
    [string]$ManagedIdentityId,
    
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

# Define thresholds for categorizing expiring secrets
$thresholds = @(
    @{ Days = 30; Label = "30 days" },
    @{ Days = 15; Label = "15 days" },
    @{ Days = 1; Label = "1 day" }
)

# Main execution starts here
Write-LogMessage "Starting App Registration Expiring Secrets Report Generation"
Write-LogMessage "Checking for secrets expiring in: 30 days, 15 days, and 1 day"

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

# Calculate cutoff dates for each threshold
$currentDate = Get-Date
$thresholdDates = @{}
foreach ($threshold in $thresholds) {
    $thresholdDates[$threshold.Days] = $currentDate.AddDays($threshold.Days)
    Write-LogMessage "Threshold $($threshold.Days) days: $($thresholdDates[$threshold.Days].ToString('yyyy-MM-dd'))"
}

# Retrieve tenant ID for querying app registrations
$tenantId = (Get-AzContext).Tenant.Id
Write-LogMessage "Retrieving app registrations in tenant $tenantId"

# Query app registrations using Microsoft Graph API
Write-LogMessage "Retrieving app registrations via Microsoft Graph API"

# Track results for full report and separate owner groups per threshold
$allResults = @()
$ownerGroupsByThreshold = @{
    30 = @{}
    15 = @{}
    1 = @{}
}

try {
    # Acquire access token for Microsoft Graph with managed identity
    Write-LogMessage "Getting Microsoft Graph access token"
    $token = $null
    try {
        $token = (Get-AzAccessToken -ResourceUrl "https://graph.microsoft.com").Token
        Write-LogMessage "Successfully acquired Graph token"
    }
    catch {
        Write-LogMessage "Error getting Graph token: $($_.Exception.Message)" -Level "ERROR"
        return @{
            Success = $false
            Error = "Failed to acquire Microsoft Graph token. This may be a permissions issue."
        }
    }
    
    # Retrieve all app registrations with pagination support
    $uri = "https://graph.microsoft.com/beta/applications?`$select=id,appId,displayName"
    $allApplications = @()
    $pageCount = 0
    
    # Handle paged results from Microsoft Graph
    do {
        $pageCount++
        Write-LogMessage "Requesting applications page $pageCount"
        
        try {
            $response = Invoke-RestMethod -Uri $uri -Headers @{Authorization = "Bearer $token"} -Method Get
            Write-LogMessage "Retrieved $($response.value.Count) applications in this page"
            $allApplications += $response.value
            $uri = $response.'@odata.nextLink'
        }
        catch {
            Write-LogMessage "Error retrieving applications: $($_.Exception.Message)" -Level "ERROR"
            $statusCode = $_.Exception.Response.StatusCode.value__
            Write-LogMessage "Status code: $statusCode" -Level "ERROR"
            
            if ($statusCode -eq 401 -or $statusCode -eq 403) {
                return @{
                    Success = $false
                    Error = "Permission denied when accessing Microsoft Graph API. Ensure the managed identity has 'Application.Read.All' permission."
                }
            }
            else {
                return @{
                    Success = $false
                    Error = "Failed to retrieve applications from Microsoft Graph API: $($_.Exception.Message)"
                }
            }
        }
    } while ($uri)
    
    Write-LogMessage "Found $($allApplications.Count) applications"
    
    # Check each application for expiring or expired credentials
    foreach ($app in $allApplications) {
        Write-LogMessage "Processing application: $($app.displayName) (AppId: $($app.appId))"
        
        # Query both password credentials (client secrets) and key credentials (certificates)
        $credentialsUri = "https://graph.microsoft.com/beta/applications/$($app.id)/passwordCredentials"
        $keyCredentialsUri = "https://graph.microsoft.com/beta/applications/$($app.id)/keyCredentials"
        
        $passwordCredentials = @()
        $keyCredentials = @()
        $hasExpiringSecrets = $false
        $secretsInfo = @()
        
        # Retrieve client secrets for this app registration
        try {
            $passwordResponse = Invoke-RestMethod -Uri $credentialsUri -Headers @{Authorization = "Bearer $token"} -Method Get
            $passwordCredentials = $passwordResponse.value
        }
        catch {
            Write-LogMessage "  Error retrieving password credentials: $($_.Exception.Message)" -Level "WARNING"
        }
        
        # Retrieve certificates for this app registration
        try {
            $keyResponse = Invoke-RestMethod -Uri $keyCredentialsUri -Headers @{Authorization = "Bearer $token"} -Method Get
            $keyCredentials = $keyResponse.value
        }
        catch {
            Write-LogMessage "  Error retrieving key credentials: $($_.Exception.Message)" -Level "WARNING"
        }
        
        # Evaluate each client secret against expiry thresholds (exclude already expired)
        # Use exclusive ranges to prevent duplicates:
        # - 1 day: 0-1 days
        # - 15 days: 2-15 days
        # - 30 days: 16-30 days
        $secretsByThreshold = @{
            30 = @()
            15 = @()
            1 = @()
        }
        
        foreach ($secret in $passwordCredentials) {
            $expiryDate = [DateTime]$secret.endDateTime
            $daysUntilExpiry = ($expiryDate - $currentDate).Days
            
            # Skip expired secrets
            if ($expiryDate -lt $currentDate) {
                Write-LogMessage "  Skipping expired secret (ID: $($secret.keyId)) - expired on $($expiryDate.ToString('yyyy-MM-dd'))"
                continue
            }
            
            # Get secret description (displayName) or fall back to keyId if no description
            $secretDescription = if (-not [string]::IsNullOrEmpty($secret.displayName)) { $secret.displayName } else { "ID: $($secret.keyId)" }
            
            # Categorize by exclusive threshold ranges
            if ($daysUntilExpiry -le 1) {
                # 0-1 days
                $status = "Expires in $daysUntilExpiry day(s)"
                $hasExpiringSecrets = $true
                $secretInfo = "Secret ($secretDescription) - $status on $($expiryDate.ToString('yyyy-MM-dd'))"
                $secretsInfo += $secretInfo
                $secretsByThreshold[1] += $secretInfo
            }
            elseif ($daysUntilExpiry -gt 1 -and $daysUntilExpiry -le 15) {
                # 2-15 days
                $status = "Expires in $daysUntilExpiry days"
                $hasExpiringSecrets = $true
                $secretInfo = "Secret ($secretDescription) - $status on $($expiryDate.ToString('yyyy-MM-dd'))"
                $secretsInfo += $secretInfo
                $secretsByThreshold[15] += $secretInfo
            }
            elseif ($daysUntilExpiry -gt 15 -and $daysUntilExpiry -le 30) {
                # 16-30 days
                $status = "Expires in $daysUntilExpiry days"
                $hasExpiringSecrets = $true
                $secretInfo = "Secret ($secretDescription) - $status on $($expiryDate.ToString('yyyy-MM-dd'))"
                $secretsInfo += $secretInfo
                $secretsByThreshold[30] += $secretInfo
            }
        }
        
        # Evaluate each certificate against expiry thresholds (exclude already expired)
        foreach ($cert in $keyCredentials) {
            $expiryDate = [DateTime]$cert.endDateTime
            $daysUntilExpiry = ($expiryDate - $currentDate).Days
            
            # Skip expired certificates
            if ($expiryDate -lt $currentDate) {
                Write-LogMessage "  Skipping expired certificate (ID: $($cert.keyId)) - expired on $($expiryDate.ToString('yyyy-MM-dd'))"
                continue
            }
            
            # Get certificate description (displayName) or fall back to keyId if no description
            $certDescription = if (-not [string]::IsNullOrEmpty($cert.displayName)) { $cert.displayName } else { "ID: $($cert.keyId)" }
            
            # Categorize by exclusive threshold ranges
            if ($daysUntilExpiry -le 1) {
                # 0-1 days
                $status = "Expires in $daysUntilExpiry day(s)"
                $hasExpiringSecrets = $true
                $certInfo = "Certificate ($certDescription) - $status on $($expiryDate.ToString('yyyy-MM-dd'))"
                $secretsInfo += $certInfo
                $secretsByThreshold[1] += $certInfo
            }
            elseif ($daysUntilExpiry -gt 1 -and $daysUntilExpiry -le 15) {
                # 2-15 days
                $status = "Expires in $daysUntilExpiry days"
                $hasExpiringSecrets = $true
                $certInfo = "Certificate ($certDescription) - $status on $($expiryDate.ToString('yyyy-MM-dd'))"
                $secretsInfo += $certInfo
                $secretsByThreshold[15] += $certInfo
            }
            elseif ($daysUntilExpiry -gt 15 -and $daysUntilExpiry -le 30) {
                # 16-30 days
                $status = "Expires in $daysUntilExpiry days"
                $hasExpiringSecrets = $true
                $certInfo = "Certificate ($certDescription) - $status on $($expiryDate.ToString('yyyy-MM-dd'))"
                $secretsInfo += $certInfo
                $secretsByThreshold[30] += $certInfo
            }
        }
        
        # Include only apps with expiring or expired credentials in the report
        if ($hasExpiringSecrets) {
            # Retrieve owner information from Microsoft Graph
            $ownerNames = @()
            $ownerEmails = @()
            $ownersUri = "https://graph.microsoft.com/v1.0/applications/$($app.id)/owners?`$select=displayName,mail,userPrincipalName"
            
            try {
                $ownersResponse = Invoke-RestMethod -Uri $ownersUri -Headers @{Authorization = "Bearer $token"} -Method Get
                foreach ($owner in $ownersResponse.value) {
                    $ownerNames += $owner.displayName
                    
                    # Prefer the mail attribute, fall back to userPrincipalName
                    if (-not [string]::IsNullOrEmpty($owner.mail)) {
                        $ownerEmails += $owner.mail
                    }
                    elseif (-not [string]::IsNullOrEmpty($owner.userPrincipalName)) {
                        $ownerEmails += $owner.userPrincipalName
                    }
                    else {
                        # Use default email if no contact info is available
                        $ownerEmails += "test@testemail.com"
                        Write-LogMessage "  Warning: No email found for owner $($owner.displayName), using fallback email" -Level "WARNING"
                    }
                }
                
                # Handle orphaned app registrations with no owners
                if ($ownerNames.Count -eq 0) {
                    $ownerNames += "No owners found"
                    $ownerEmails += "test@testemail.com"
                }
            }
            catch {
                Write-LogMessage "  Error retrieving owners: $($_.Exception.Message)" -Level "WARNING"
                $ownerNames += "Error retrieving owners"
                $ownerEmails += "test@testemail.com"
            }
            
            # Create result object for archival
            $result = [PSCustomObject]@{
                AppDisplayName = $app.displayName
                AppId = $app.appId
                ObjectId = $app.id
                SecretsStatus = ($secretsInfo -join '; ')
                Owners = ($ownerNames -join '; ')
                ContactInfo = ($ownerEmails -join '; ')
            }
            
            $allResults += $result
            
            # Organize app registrations by owner email AND threshold for individualized emails
            # Force array treatment to prevent string indexing with single items
            $emails = [System.Collections.ArrayList]::new()
            $owners = [System.Collections.ArrayList]::new()
            
            foreach ($e in $ownerEmails) {
                $trimmed = $e.Trim().ToLower()
                if ($trimmed -ne '') { [void]$emails.Add($trimmed) }
            }
            
            foreach ($o in $ownerNames) {
                $trimmed = $o.Trim()
                if ($trimmed -ne '') { [void]$owners.Add($trimmed) }
            }
            
            # Create or update owner groups for email distribution per threshold
            foreach ($thresholdDays in @(1, 15, 30)) {
                if ($secretsByThreshold[$thresholdDays].Count -gt 0) {
                    for ($i = 0; $i -lt $emails.Count; $i++) {
                        $email = $emails[$i]
                        $ownerName = if ($i -lt $owners.Count) { $owners[$i] } else { $email }
                        
                        if (-not $ownerGroupsByThreshold[$thresholdDays].ContainsKey($email)) {
                            $ownerGroupsByThreshold[$thresholdDays][$email] = @{
                                name = if ($email -eq "test@testemail.com") { "Cloud Operations" } else { $ownerName }
                                appRegistrations = @()
                            }
                        }
                        
                        $ownerGroupsByThreshold[$thresholdDays][$email].appRegistrations += @{
                            AppDisplayName = $app.displayName
                            AppId = $app.appId
                            ObjectId = $app.id
                            SecretsStatus = ($secretsByThreshold[$thresholdDays] -join '; ')
                            AllOwners = ($owners -join '; ')
                            IsOrphaned = ($ownerNames -contains "No owners found")
                        }
                    }
                }
            }
        }
    }
}
catch {
    Write-LogMessage "Error accessing Microsoft Graph API: $($_.Exception.Message)" -Level "ERROR"
    return @{
        Success = $false
        Error = "Error accessing Microsoft Graph API: $($_.Exception.Message)"
    }
}

Write-LogMessage "Found $($allResults.Count) app registrations with expiring secrets"

# Count unique contacts across all thresholds
$allUniqueContacts = @{}
foreach ($thresholdDays in @(1, 15, 30)) {
    # Use GetEnumerator() to reliably iterate over hashtable keys
    $ownerGroupsByThreshold[$thresholdDays].GetEnumerator() | ForEach-Object {
        $allUniqueContacts[$_.Key] = $true
    }
}

Write-LogMessage "Total unique contacts across all thresholds: $($allUniqueContacts.Count)"
Write-LogMessage "Contacts for 30-day threshold: $($ownerGroupsByThreshold[30].Count)"
Write-LogMessage "Contacts for 15-day threshold: $($ownerGroupsByThreshold[15].Count)"
Write-LogMessage "Contacts for 1-day threshold: $($ownerGroupsByThreshold[1].Count)"

$reportDate = Get-Date -Format "yyyy-MM-dd"

# Return to automation account subscription context to invoke the email sender runbook
Write-LogMessage "Switching back to automation account subscription for email sender calls"
try {
    Set-AzContext -SubscriptionId $AutomationSubscriptionId | Out-Null
    Write-LogMessage "Successfully switched to automation subscription context"
}
catch {
    Write-LogMessage "Failed to switch to automation subscription: $($_.Exception.Message)" -Level "ERROR"
}

# Invoke the email sender runbook for each owner group per threshold
$emailJobs = @()

# Process each threshold (30, 15, 1 day) and send separate emails
foreach ($thresholdDays in @(30, 15, 1)) {
    $thresholdLabel = if ($thresholdDays -eq 1) { "1 day" } else { "$thresholdDays days" }
    $ownerGroups = $ownerGroupsByThreshold[$thresholdDays]
    
    if ($ownerGroups.Count -eq 0) {
        Write-LogMessage "No app registrations found for $thresholdLabel threshold, skipping emails"
        continue
    }
    
    Write-LogMessage ""
    Write-LogMessage "=== Processing emails for $thresholdLabel threshold ==="
    Write-LogMessage "Total contacts for this threshold: $($ownerGroups.Count)"
    
    # Send individualized emails to each owner with their specific app registrations for this threshold
    # Use GetEnumerator() to reliably iterate over hashtable keys (prevents character iteration)
    $ownerGroups.GetEnumerator() | ForEach-Object {
        $email = $_.Key
        $ownerData = $_.Value
        
        Write-LogMessage "Starting email job for: $email ($($ownerData.appRegistrations.Count) app registrations - $thresholdLabel threshold)"
        
        try {
            # Create personalized CSV attachment for this recipient using app registration data
            $attachmentContent = ""
            $attachmentName = ""
            if ($ownerData.appRegistrations.Count -gt 0) {
                # Build CSV from the app registration objects directly
                $contactAppRegistrations = $ownerData.appRegistrations | ForEach-Object {
                    [PSCustomObject]@{
                        AppDisplayName = $_.AppDisplayName
                        AppId = $_.AppId
                        ObjectId = $_.ObjectId
                        SecretsStatus = $_.SecretsStatus
                        AllOwners = $_.AllOwners
                    }
                }
                
                $csvData = $contactAppRegistrations | ConvertTo-Csv -NoTypeInformation
                $csvString = $csvData -join [Environment]::NewLine
                # Base64 encode for passing as a string parameter
                $attachmentContent = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($csvString))
                $attachmentName = "AppRegistration-ExpiringSecrets-$($thresholdLabel.Replace(' ', ''))-$($email.Split('@')[0])-$reportDate.csv"
            }
            
            # Package report metadata for the email sender
            $jsonOutput = @{
                reportDate = $reportDate
                reportDateTime = (Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC")
                reportType = "App Registration Expiring Secrets Report"
                expiryThreshold = $thresholdLabel
                contacts = @{
                    $email = $ownerData
                }
            }
            $jsonData = $jsonOutput | ConvertTo-Json -Depth 10
            
            # Email runbook parameters
            $emailParams = @{
                Recipients = @($email)
                Subject = "App Registration Expiring Secrets Report - $reportDate - $($ownerData.appRegistrations.Count) App(s) Expiring in $thresholdLabel"
                Body = "You are listed as the owner for $($ownerData.appRegistrations.Count) app registration(s) with secrets expiring in $thresholdLabel. Please review and renew the secrets as soon as possible. If the app registration is no longer required, it must be deleted. Detailed information is attached."
                ReportType = "App Registration Expiring Secrets Report ($thresholdLabel)"
                ResourceType = "App Registrations"
                ManagedIdentityId = $ManagedIdentityId
                AttachmentContent = $attachmentContent
                AttachmentName = $attachmentName
                AdditionalMetadata = (@{
                    reportData = $jsonData
                    contactEmail = $email
                    resourceCount = $ownerData.appRegistrations.Count
                    expiryThreshold = $thresholdLabel
                } | ConvertTo-Json -Compress -Depth 10)
            }
            
            # Invoke the Universal Email Sender runbook asynchronously
            $job = Start-AzAutomationRunbook `
                -AutomationAccountName $AutomationAccountName `
                -ResourceGroupName $ResourceGroupName `
                -Name "Send-UniversalReportEmail" `
                -Parameters $emailParams
            
            Write-LogMessage "Email job started: $($job.JobId) (with $($ownerData.appRegistrations.Count) app registration details)"
            
            $emailJobs += @{
                success = $true
                jobId = $job.JobId
                recipients = @($email)
                resourceCount = $ownerData.appRegistrations.Count
                threshold = $thresholdLabel
            }
        }
        catch {
            Write-LogMessage "Failed to start email job for $email : $($_.Exception.Message)" -Level "ERROR"
            $emailJobs += @{
                success = $false
                error = $_.Exception.Message
                recipients = @($email)
                resourceCount = $ownerData.appRegistrations.Count
                threshold = $thresholdLabel
            }
        }
        
        # Brief delay between email jobs to avoid overwhelming the email runbook
        Start-Sleep -Milliseconds 500
    }
}

# Send full CSV report to test@testemail.com
Write-LogMessage ""
Write-LogMessage "=== Sending full report to Cloud Operations ==="
if ($allResults.Count -gt 0) {
    try {
        # Reuse $allResults for full CSV (already contains all app registrations with expiring secrets)
        $fullCsvData = $allResults | ConvertTo-Csv -NoTypeInformation
        $fullCsvString = $fullCsvData -join [Environment]::NewLine
        $fullAttachmentContent = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($fullCsvString))
        $fullAttachmentName = "AppRegistration-ExpiringSecrets-Full-Report-$reportDate.csv"
        
        $cloudOpsEmailParams = @{
            Recipients = @("test@testemail.com")
            Subject = "App Registration Expiring Secrets - Full Report - $reportDate - $($allResults.Count) Total App(s)"
            Body = "This is the complete report of all app registrations with secrets expiring in 30 days, 15 days, or 1 day. Total: $($allResults.Count) app registrations. Individual owners have been notified separately. If any app registration is no longer required, it must be deleted."
            ReportType = "App Registration Expiring Secrets - Full Report"
            ResourceType = "App Registrations"
            ManagedIdentityId = $ManagedIdentityId
            AttachmentContent = $fullAttachmentContent
            AttachmentName = $fullAttachmentName
        }
        
        $cloudOpsJob = Start-AzAutomationRunbook `
            -AutomationAccountName $AutomationAccountName `
            -ResourceGroupName $ResourceGroupName `
            -Name "Send-UniversalReportEmail" `
            -Parameters $cloudOpsEmailParams
        
        Write-LogMessage "Full report email job started for Cloud Operations: $($cloudOpsJob.JobId)"
        
        $emailJobs += @{
            success = $true
            jobId = $cloudOpsJob.JobId
            recipients = @("test@testemail.com")
            resourceCount = $allResults.Count
            isFullReport = $true
        }
    }
    catch {
        Write-LogMessage "Failed to start full report email job: $($_.Exception.Message)" -Level "ERROR"
        $emailJobs += @{
            success = $false
            error = $_.Exception.Message
            recipients = @("test@testemail.com")
            resourceCount = $allResults.Count
            isFullReport = $true
        }
    }
}
else {
    Write-LogMessage "No app registrations with expiring secrets found, skipping Cloud Operations email"
}

# Calculate final statistics for monitoring/logging
$successfulJobs = ($emailJobs | Where-Object { $_.success -eq $true }).Count
$failedJobs = ($emailJobs | Where-Object { $_.success -eq $false }).Count

Write-LogMessage ""
Write-LogMessage "=== EXECUTION SUMMARY ==="
Write-LogMessage "Total app registrations found: $($allApplications.Count)"
Write-LogMessage "App registrations with expiring secrets: $($allResults.Count)"
Write-LogMessage "Total unique contacts (all thresholds): $($allUniqueContacts.Count)"
Write-LogMessage "  - 30-day threshold contacts: $($ownerGroupsByThreshold[30].Count)"
Write-LogMessage "  - 15-day threshold contacts: $($ownerGroupsByThreshold[15].Count)"
Write-LogMessage "  - 1-day threshold contacts: $($ownerGroupsByThreshold[1].Count)"
Write-LogMessage "Email jobs started successfully: $successfulJobs"
Write-LogMessage "Email jobs failed to start: $failedJobs"
Write-LogMessage "Script completed at: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') UTC"

# Write accumulated logs to output streams
Write-Verbose $logOutput.ToString()
Write-Output $logOutput.ToString()

# Return structured result for monitoring and job chaining
return @{
    Success = ($failedJobs -eq 0)
    TotalAppRegistrations = if ($allApplications) { $allApplications.Count } else { 0 }
    AppRegistrationsWithExpiringSecrets = $allResults.Count
    TotalContacts = $allUniqueContacts.Count
    EmailJobsStarted = $successfulJobs
    EmailJobsFailed = $failedJobs
    EmailJobs = $emailJobs
}

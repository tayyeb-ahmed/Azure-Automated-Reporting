# Get-KeyVaultAccessPolicies.ps1
# Generates reports of Key Vaults using legacy access policies instead of RBAC
# Groups resources by contact email and sends individualized emails via Send-UniversalReportEmail
# Helps identify Key Vaults that should be migrated to RBAC authorization model

param(
    [Parameter(Mandatory=$false)]
    [string]$ManagedIdentityId,
    
    [Parameter(Mandatory=$false)]
    [string]$StorageAccountName,
    
    [Parameter(Mandatory=$false)]
    [string]$ContainerName = "keyvault-access-policies",
    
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
Write-LogMessage "Starting Key Vault Access Policies Report Generation"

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

# Query Key Vaults across all subscriptions using Az cmdlets
Write-LogMessage "Getting Key Vaults with access policies from all subscriptions"

$results = @()
$detailedAccessPolicies = @()

try {
    # Retrieve all subscriptions accessible to the managed identity
    $subscriptions = Get-AzSubscription
    Write-LogMessage "Found $($subscriptions.Count) subscriptions to process"
    
    # Iterate through each subscription to find Key Vaults
    foreach ($subscription in $subscriptions) {
        Write-LogMessage "Processing subscription: $($subscription.Name)"
        
        try {
            # Switch context to the target subscription
            Set-AzContext -SubscriptionId $subscription.Id | Out-Null
            
            # Retrieve all Key Vaults in this subscription
            $keyVaults = Get-AzKeyVault
            
            foreach ($kv in $keyVaults) {
                # Fetch full details to inspect access policy configuration
                $kvDetails = Get-AzKeyVault -VaultName $kv.VaultName -ResourceGroupName $kv.ResourceGroupName
                
                # Filter for vaults using legacy access policies instead of RBAC
                if ($kvDetails.AccessPolicies -and $kvDetails.AccessPolicies.Count -gt 0) {
                    $result = [PSCustomObject]@{
                        subscriptionName = $subscription.Name
                        subscriptionId = $subscription.Id
                        KeyVaultName = $kv.VaultName
                        resourceGroup = $kv.ResourceGroupName
                        location = $kv.Location
                        AccessPoliciesCount = $kvDetails.AccessPolicies.Count
                        ApplicationTag = if ($kv.Tags -and $kv.Tags.ContainsKey("application")) { $kv.Tags["application"] } else { $null }
                        ContactInfoTag = if ($kv.Tags -and $kv.Tags.ContainsKey("contact-info")) { $kv.Tags["contact-info"] } else { $null }
                        AccessPolicies = $kvDetails.AccessPolicies
                    }
                    $results += $result
                    
                    # Expand each access policy into a separate row for detailed CSV report
                    foreach ($policy in $kvDetails.AccessPolicies) {
                        $detailedAccessPolicies += [PSCustomObject]@{
                            SubscriptionName = $subscription.Name
                            SubscriptionId = $subscription.Id
                            KeyVaultName = $kv.VaultName
                            ResourceGroup = $kv.ResourceGroupName
                            Location = $kv.Location
                            ApplicationTag = if ($result.ApplicationTag) { $result.ApplicationTag } else { "Not Specified" }
                            ContactInfo = if ($result.ContactInfoTag) { $result.ContactInfoTag } else { "test@testemail.com" }
                            ObjectId = $policy.ObjectId
                            TenantId = $policy.TenantId
                            ApplicationId = if ($policy.ApplicationId) { $policy.ApplicationId } else { "N/A" }
                            DisplayName = if ($policy.DisplayName) { $policy.DisplayName } else { "Unknown" }
                            PermissionsToKeys = if ($policy.PermissionsToKeys) { ($policy.PermissionsToKeys -join ", ") } else { "None" }
                            PermissionsToSecrets = if ($policy.PermissionsToSecrets) { ($policy.PermissionsToSecrets -join ", ") } else { "None" }
                            PermissionsToCertificates = if ($policy.PermissionsToCertificates) { ($policy.PermissionsToCertificates -join ", ") } else { "None" }
                            PermissionsToStorage = if ($policy.PermissionsToStorage) { ($policy.PermissionsToStorage -join ", ") } else { "None" }
                        }
                    }
                }
            }
            
            Write-LogMessage "Found $($keyVaults.Count) Key Vaults in subscription $($subscription.Name)"
        }
        catch {
            Write-LogMessage "Error processing subscription $($subscription.Name): $($_.Exception.Message)" -Level "WARNING"
        }
    }
    
    Write-LogMessage "Total Key Vaults with access policies found: $($results.Count)"
    Write-LogMessage "Total access policy entries: $($detailedAccessPolicies.Count)"
}
catch {
    Write-LogMessage "Error getting Key Vaults: $($_.Exception.Message)" -Level "ERROR"
    return @{
        Success = $false
        Error = "Failed to get Key Vaults: $($_.Exception.Message)"
    }
}

# Prepare results for email distribution
$allResults = @()
$ownerGroups = @{}

# Process each Key Vault and group by contact email
foreach ($kv in $results) {
    # Create result object for archival
    $result = [PSCustomObject]@{
        SubscriptionName = $kv.subscriptionName
        SubscriptionId = $kv.subscriptionId
        KeyVaultName = $kv.KeyVaultName
        ResourceGroup = $kv.resourceGroup
        Location = $kv.location
        AccessPoliciesCount = $kv.AccessPoliciesCount
        ApplicationTag = if ($kv.ApplicationTag) { $kv.ApplicationTag } else { "Not Specified" }
        ContactInfo = if ($kv.ContactInfoTag) { $kv.ContactInfoTag } else { "test@testemail.com" }
    }
    
    $allResults += $result
    
    # Parse contact-info tag which may contain multiple emails separated by commas or semicolons
    $contactEmails = if ($kv.ContactInfoTag) {
        $kv.ContactInfoTag -split '[,;]' | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ -ne '' }
    } else {
        @("test@testemail.com")
    }
    
    # Organize Key Vaults by contact email for individualized emails
    foreach ($contactEmail in $contactEmails) {
        if (-not $ownerGroups.ContainsKey($contactEmail)) {
            $ownerGroups[$contactEmail] = @{
                name = if ($contactEmail -eq "test@testemail.com") { "Cloud Operations" } else { $contactEmail.Split('@')[0] }
                keyVaults = @()
            }
        }
        
        $ownerGroups[$contactEmail].keyVaults += @{
            SubscriptionName = $kv.subscriptionName
            KeyVaultName = $kv.KeyVaultName
            ResourceGroup = $kv.resourceGroup
            Location = $kv.location
            AccessPoliciesCount = $kv.AccessPoliciesCount
            Application = if ($kv.ApplicationTag) { $kv.ApplicationTag } else { "Not Specified" }
        }
    }
}

Write-LogMessage "Found $($allResults.Count) Key Vaults with access policies"

# Package report metadata for the email sender
$currentDate = Get-Date -Format "yyyy-MM-dd"
$jsonOutput = @{
    reportDate = $currentDate
    reportDateTime = (Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC")
    reportType = "Key Vault Access Policies Report"
    totalKeyVaults = $allResults.Count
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

# Send individualized emails to each contact with their specific Key Vaults
foreach ($email in $ownerGroups.Keys) {
    $ownerData = $ownerGroups[$email]
    
    Write-LogMessage "Starting email job for: $email ($($ownerData.keyVaults.Count) Key Vaults)"
    
    try {
        # Build a detailed CSV attachment containing only this contact's Key Vault access policies
        $contactAccessPolicies = @()
        foreach ($kv in $results) {
            # Determine if this Key Vault belongs to this contact
            $contactEmails = if ($kv.ContactInfoTag) {
                $kv.ContactInfoTag -split '[,;]' | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ -ne '' }
            } else {
                @("test@testemail.com")
            }
            
            if ($contactEmails -contains $email) {
                # Add all access policies for this key vault
                $contactSpecificPolicies = $detailedAccessPolicies | Where-Object { 
                    $_.KeyVaultName -eq $kv.KeyVaultName -and $_.SubscriptionId -eq $kv.subscriptionId 
                }
                $contactAccessPolicies += $contactSpecificPolicies
            }
        }
        
        # Create personalized CSV attachment for this recipient
        $attachmentContent = ""
        $attachmentName = ""
        if ($contactAccessPolicies.Count -gt 0) {
            $csvData = $contactAccessPolicies | ConvertTo-Csv -NoTypeInformation
            $csvString = $csvData -join [Environment]::NewLine
            # Base64 encode for passing as a string parameter
            $attachmentContent = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($csvString))
            $attachmentName = "KeyVault-AccessPolicies-Details-$($email.Split('@')[0])-$currentDate.csv"
        }
        
        $emailParams = @{
            Recipients = @($email)
            Subject = "Key Vault Access Policies Report - $currentDate - $($ownerData.keyVaults.Count) Key Vault(s) Found"
            Body = "You are listed as the contact for $($ownerData.keyVaults.Count) Key Vault(s) leveraging Access Policies. Please perform an audit on the access policies on these Key Vaults and take the necessary actions to update as needed. Detailed access policy information is attached."
            ReportType = "Key Vault Access Policies Report"
            ResourceType = "Key Vaults"
            ManagedIdentityId = $ManagedIdentityId
            AttachmentContent = $attachmentContent
            AttachmentName = $attachmentName
            AdditionalMetadata = (@{
                reportData = $jsonData
                contactEmail = $email
                resourceCount = $ownerData.keyVaults.Count
                attachmentPolicyCount = $contactAccessPolicies.Count
            } | ConvertTo-Json -Compress -Depth 10)
        }
        
        # Invoke the Universal Email Sender runbook asynchronously
        $job = Start-AzAutomationRunbook `
            -AutomationAccountName $AutomationAccountName `
            -ResourceGroupName $ResourceGroupName `
            -Name "Send-UniversalReportEmail" `
            -Parameters $emailParams
        
        Write-LogMessage "Email job started: $($job.JobId) (with $($contactAccessPolicies.Count) access policy details)"
        
        $emailJobs += @{
            success = $true
            jobId = $job.JobId
            recipients = @($email)
            resourceCount = $ownerData.keyVaults.Count
            attachmentPolicyCount = $contactAccessPolicies.Count
        }
    }
    catch {
        Write-LogMessage "Failed to start email job for $email : $($_.Exception.Message)" -Level "ERROR"
        $emailJobs += @{
            success = $false
            error = $_.Exception.Message
            recipients = @($email)
            resourceCount = $ownerData.keyVaults.Count
        }
    }
    
    # Brief delay between email jobs to avoid overwhelming the email runbook
    Start-Sleep -Milliseconds 500
}

# Send comprehensive report to cloudoperations with ALL Key Vaults
Write-LogMessage "Sending report to test@testemail.com with all Key Vault access policies"

try {
    # Create full CSV from existing $allResults (reusing existing object)
    
    # Create full detailed access policies CSV
    $detailedCsvData = $detailedAccessPolicies | ConvertTo-Csv -NoTypeInformation
    $detailedCsvString = $detailedCsvData -join [Environment]::NewLine
    $detailedCsvBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($detailedCsvString))
    $detailedCsvName = "KeyVault-AccessPolicies-Detailed-Complete-$currentDate.csv"
    
    $cloudOpsEmailParams = @{
        Recipients = @("test@testemail.com")
        Subject = "Key Vault Access Policies - Complete Report - $currentDate - $($allResults.Count) Key Vault(s)"
        Body = "Report of all Key Vaults leveraging Access Policies across all subscriptions. This report includes $($allResults.Count) Key Vaults with $($detailedAccessPolicies.Count) total access policy entries. Detailed access policy information is attached."
        ReportType = "Key Vault Access Policies Report"
        ResourceType = "Key Vaults"
        ManagedIdentityId = $ManagedIdentityId
        AttachmentContent = $detailedCsvBase64
        AttachmentName = $detailedCsvName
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
    
    Write-LogMessage "CloudOps email job started: $($cloudOpsJob.JobId) (with $($detailedAccessPolicies.Count) access policy details)"
    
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
Write-LogMessage "Total Key Vaults with access policies found: $($allResults.Count)"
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
    TotalKeyVaults = $allResults.Count
    TotalContacts = $ownerGroups.Count
    EmailJobsStarted = $successfulJobs
    EmailJobsFailed = $failedJobs
    EmailJobs = $emailJobs
}

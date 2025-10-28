# Template-NewReport.ps1
# Template for creating new report generation runbooks
# 
# This template provides a standardized structure for creating new Azure Automation runbooks
# that generate reports and send emails via the Universal Email Sender.
#
# Usage:
# 1. Copy this file and rename it: Get-{ResourceType}.ps1
# 2. Update parameters and variables for your specific report
# 3. Implement resource query logic in the QUERY RESOURCES section
# 4. Customize data processing and email content
# 5. Deploy via pipeline
#
# See RUNBOOK_GUIDE.md for complete documentation

param(
    # Standard parameters loaded from Automation Variables if not provided
    [Parameter(Mandatory=$false)]
    [string]$ManagedIdentityId,
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationAccountName,
    
    [Parameter(Mandatory=$false)]
    [string]$ResourceGroupName,
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationSubscriptionId,
    
    # Add custom parameters specific to your report requirements
    [Parameter(Mandatory=$false)]
    [int]$DaysThreshold = 30,
    
    [Parameter(Mandatory=$false)]
    [string[]]$CcRecipients,
    
    # Dry run mode for testing without sending actual emails
    [Parameter(Mandatory=$false)]
    [switch]$DryRun = $false
)

# ============================================================================
# INITIALIZATION
# ============================================================================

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

Write-LogMessage "=== REPORT GENERATION STARTED ==="
Write-LogMessage "Report Type: Your Custom Report"  # UPDATE: Set your report type
Write-LogMessage "Dry Run Mode: $DryRun"

# ============================================================================
# READ AUTOMATION VARIABLES
# ============================================================================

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

# Load runbook-specific parameters using prefixed variable names
# Examples:
# if ([string]::IsNullOrEmpty($Recipients)) {
#     $Recipients = Get-AutomationVariable -Name "RunbookName_Recipients"
# }
# if ([string]::IsNullOrEmpty($CcRecipients)) {
#     $CcRecipients = Get-AutomationVariable -Name "RunbookName_CcRecipients"
# }

# Convert CC recipients parameter to array format
if ($null -eq $CcRecipients -or $CcRecipients.Count -eq 0) {
    $ccRecipients = @()
} elseif ($CcRecipients -is [string]) {
    # If it's a single string (from Automation Variable), split it
    $ccRecipients = $CcRecipients -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }
} else {
    # Already an array, just ensure it's clean
    $ccRecipients = @($CcRecipients | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

Write-LogMessage "Configuration loaded - Managed Identity: $ManagedIdentityId"
if ($ccRecipients.Count -gt 0) {
    Write-LogMessage "CC Recipients: $($ccRecipients -join ', ')"
}

# ============================================================================
# CONNECT TO AZURE
# ============================================================================

# Authenticate to Azure using the automation account's managed identity
Write-LogMessage "Connecting to Azure with managed identity"
try {
    Connect-AzAccount -Identity -AccountId $ManagedIdentityId | Out-Null
    Write-LogMessage "Successfully connected to Azure"
}
catch {
    Write-LogMessage "Failed to connect to Azure: $($_.Exception.Message)" -Level "ERROR"
    return @{
        Success = $false
        Error = "Failed to connect to Azure: $($_.Exception.Message)"
    }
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

# ============================================================================
# QUERY RESOURCES
# ============================================================================

# Query Azure resources using appropriate method for your resource type
Write-LogMessage "Querying Azure resources"
$results = @()

try {
    # OPTION A: Query using Azure PowerShell cmdlets
    # Use this for most Azure resources accessible via Az modules
    <#
    # Retrieve all subscriptions accessible to the managed identity
    $subscriptions = Get-AzSubscription
    Write-LogMessage "Found $($subscriptions.Count) subscriptions to process"
    
    # Iterate through each subscription to query resources
    foreach ($subscription in $subscriptions) {
        Write-LogMessage "Processing subscription: $($subscription.Name)"
        
        try {
            # Switch context to the target subscription
            Set-AzContext -SubscriptionId $subscription.Id | Out-Null
            
            # CUSTOMIZE: Replace with your specific resource query
            $resources = Get-AzResource -ResourceType "Microsoft.Compute/disks"
            
            foreach ($resource in $resources) {
                $result = [PSCustomObject]@{
                    SubscriptionName = $subscription.Name
                    SubscriptionId = $subscription.Id
                    ResourceName = $resource.Name
                    ResourceGroup = $resource.ResourceGroupName
                    Location = $resource.Location
                    # CUSTOMIZE: Add more properties specific to your resource type
                }
                $results += $result
            }
            
            Write-LogMessage "Found $($resources.Count) resources in subscription $($subscription.Name)"
        }
        catch {
            Write-LogMessage "Error processing subscription $($subscription.Name): $($_.Exception.Message)" -Level "WARNING"
        }
    }
    #>
    
    # OPTION B: Query using Microsoft Graph API
    # Use this for EntraID resources like app registrations, users, groups
    <#
    # Acquire Microsoft Graph access token using managed identity
    $resourceUri = "https://graph.microsoft.com/"
    $tokenAuthUri = $env:IDENTITY_ENDPOINT + "?resource=$resourceUri&api-version=2019-08-01&client_id=$ManagedIdentityId"
    $headers = @{"X-IDENTITY-HEADER"=$env:IDENTITY_HEADER}
    
    $tokenResponse = Invoke-RestMethod -Method Get -Headers $headers -Uri $tokenAuthUri
    $accessToken = $tokenResponse.access_token
    
    $graphHeaders = @{
        "Authorization" = "Bearer $accessToken"
        "Content-Type" = "application/json"
    }
    
    # CUSTOMIZE: Update the Graph API endpoint for your needs
    $uri = "https://graph.microsoft.com/v1.0/applications?`$select=displayName,appId"
    $response = Invoke-RestMethod -Uri $uri -Method GET -Headers $graphHeaders
    
    $results = $response.value
    #>
    
    Write-LogMessage "Total resources found: $($results.Count)"
}
catch {
    Write-LogMessage "Error querying resources: $($_.Exception.Message)" -Level "ERROR"
    return @{
        Success = $false
        Error = "Failed to query resources: $($_.Exception.Message)"
    }
}

# ============================================================================
# PROCESS AND FORMAT DATA
# ============================================================================

# Transform raw query results into structured report data
Write-LogMessage "Processing and formatting data"
$allResults = @()
$allItemsForEmail = @()

# Process each item and prepare for report output
foreach ($item in $results) {
    # CUSTOMIZE: Process each item and create result objects
    
    # Create result object for CSV archival
    $result = [PSCustomObject]@{
        SubscriptionName = $item.subscriptionName
        SubscriptionId = $item.subscriptionId
        ResourceName = $item.name
        ResourceGroup = $item.resourceGroup
        Location = $item.location
        # CUSTOMIZE: Add properties relevant to your report
        ContactInfo = if ($item.contactInfo) { $item.contactInfo } else { "test@testemail.com" }
    }
    
    $allResults += $result
    
    # Create simplified object for email display
    $emailItem = @{
        SubscriptionName = $item.subscriptionName
        ResourceName = $item.name
        ResourceGroup = $item.resourceGroup
        Location = $item.location
        # CUSTOMIZE: Add properties to display in email
        ContactInfo = if ($item.contactInfo) { $item.contactInfo } else { "Not Specified" }
    }
    
    $allItemsForEmail += $emailItem
}

Write-LogMessage "Processed $($allResults.Count) items"

# ============================================================================
# GENERATE CSV REPORT FOR EMAIL ATTACHMENT
# ============================================================================

# Generate CSV file to attach to email

$blobName = ""
$csvContentBase64 = ""

if ($allResults.Count -gt 0) {
    Write-LogMessage "Generating CSV report for email attachment"
    
    $csvData = $allResults | ConvertTo-Csv -NoTypeInformation
    $csvContent = $csvData -join [Environment]::NewLine
    
    # Base64 encoding allows CSV to be passed as a string parameter to the email runbook
    $csvBytes = [System.Text.Encoding]::UTF8.GetBytes($csvContent)
    $csvContentBase64 = [System.Convert]::ToBase64String($csvBytes)
    
    # Set filename for email attachment
    $blobName = "your-report-$(Get-Date -Format 'yyyy-MM-dd-HHmmss').csv"
    
    Write-LogMessage "CSV report generated: $blobName"
}
else {
    Write-LogMessage "No results to generate report" -Level "WARNING"
}

# ============================================================================
# SEND EMAILS VIA UNIVERSAL EMAIL SENDER
# ============================================================================

# Prepare email parameters and invoke Send-UniversalReportEmail
Write-LogMessage "Preparing to send emails"

# Package report metadata and data for the email sender
$currentDate = Get-Date -Format "yyyy-MM-dd"
$jsonOutput = @{
    reportDate = $currentDate
    reportDateTime = (Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC")
    reportType = "Your Custom Report"  # CUSTOMIZE: Set your report type
    totalItems = $allResults.Count
    items = $allItemsForEmail
}

# Serialize to JSON for passing to the email runbook
$jsonData = $jsonOutput | ConvertTo-Json -Depth 10

# Track email job results
$emailJobs = @()

# CUSTOMIZE: Define your recipients
# OPTION 1: Send to specific recipients with CSV attachment
$toRecipients = @("recipient1@example.com")  # CUSTOMIZE: Update recipients
$ccRecipients = @("cc1@example.com")  # CUSTOMIZE: Update CC recipients

Write-LogMessage "Preparing to send email to: $($toRecipients -join ', ')"

if (-not $DryRun) {
    try {
        # Return to automation account subscription context to invoke the email sender runbook
        Set-AzContext -SubscriptionId $AutomationSubscriptionId | Out-Null
        
        $emailParams = @{
            Recipients = $toRecipients
            CcRecipients = $ccRecipients
            Subject = "Your Custom Report - $currentDate - $($allItemsForEmail.Count) Item(s) Found"  # CUSTOMIZE: Update subject
            Body = "Please review the attached report containing Azure resources that require your attention."  # CUSTOMIZE: Update body
            ReportType = "Your Custom Report"  # CUSTOMIZE: Update report type
            ResourceType = "Your Resources"  # CUSTOMIZE: Update resource type
            ManagedIdentityId = $ManagedIdentityId
            AttachmentContent = $csvContentBase64
            AttachmentName = $blobName
            AdditionalMetadata = (@{
                reportData = $jsonData
                resourceCount = $allItemsForEmail.Count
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
            recipients = $toRecipients + $ccRecipients
            resourceCount = $allItemsForEmail.Count
        }
    }
    catch {
        Write-LogMessage "Failed to start email job: $($_.Exception.Message)" -Level "ERROR"
        $emailJobs += @{
            success = $false
            error = $_.Exception.Message
            recipients = $toRecipients + $ccRecipients
            resourceCount = $allItemsForEmail.Count
        }
    }
}
else {
    Write-LogMessage "DRY RUN: Email would be sent to: $($toRecipients -join ', ')" -Level "WARNING"
    $emailJobs += @{
        success = $true
        dryRun = $true
        recipients = $toRecipients + $ccRecipients
        resourceCount = $allItemsForEmail.Count
    }
}

# OPTION 2: Send individualized emails grouped by contact
# Use this pattern for sending personalized emails to each resource owner
<#
# Group results by contact email
$groupedByContact = $allResults | Group-Object -Property ContactInfo

# Send individualized emails to each contact
foreach ($group in $groupedByContact) {
    $contactEmail = $group.Name
    $contactItems = $group.Group
    
    # Skip invalid or default emails if needed
    if ([string]::IsNullOrEmpty($contactEmail) -or $contactEmail -eq "test@testemail.com") {
        continue
    }
    
    Write-LogMessage "Preparing email for $contactEmail with $($contactItems.Count) items"
    
    if (-not $DryRun) {
        try {
            # Package contact-specific data for personalized email
            $contactJsonOutput = @{
                reportDate = $currentDate
                reportDateTime = (Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC")
                reportType = "Your Custom Report"
                contacts = @{
                    $contactEmail = @{
                        name = $contactEmail
                        items = $contactItems
                    }
                }
            }
            
            $contactJsonData = $contactJsonOutput | ConvertTo-Json -Depth 10
            
            # Return to automation account subscription context
            Set-AzContext -SubscriptionId $AutomationSubscriptionId | Out-Null
            
            $emailParams = @{
                Recipients = @($contactEmail)
                Subject = "Your Resources - $currentDate - $($contactItems.Count) Item(s)"
                Body = "You are receiving this email because you are listed as the contact for these resources."
                ReportType = "Your Custom Report"
                ResourceType = "Your Resources"
                ManagedIdentityId = $ManagedIdentityId
                AdditionalMetadata = (@{
                    reportData = $contactJsonData
                    resourceCount = $contactItems.Count
                } | ConvertTo-Json -Compress -Depth 10)
            }
            
            # Invoke the Universal Email Sender runbook asynchronously
            $job = Start-AzAutomationRunbook `
                -AutomationAccountName $AutomationAccountName `
                -ResourceGroupName $ResourceGroupName `
                -Name "Send-UniversalReportEmail" `
                -Parameters $emailParams
            
            Write-LogMessage "Email job started for $contactEmail : $($job.JobId)"
            
            $emailJobs += @{
                success = $true
                jobId = $job.JobId
                recipient = $contactEmail
                resourceCount = $contactItems.Count
            }
            
            # Brief delay between email jobs to avoid overwhelming the email runbook
            Start-Sleep -Milliseconds 500
        }
        catch {
            Write-LogMessage "Failed to start email job for $contactEmail : $($_.Exception.Message)" -Level "ERROR"
            $emailJobs += @{
                success = $false
                error = $_.Exception.Message
                recipient = $contactEmail
                resourceCount = $contactItems.Count
            }
        }
    }
    else {
        Write-LogMessage "DRY RUN: Email would be sent to $contactEmail" -Level "WARNING"
    }
}
#>

# ============================================================================
# SUMMARY AND RETURN
# ============================================================================

# Calculate final statistics for monitoring/logging
$successfulJobs = ($emailJobs | Where-Object { $_.success -eq $true }).Count
$failedJobs = ($emailJobs | Where-Object { $_.success -eq $false }).Count

Write-LogMessage ""
Write-LogMessage "=== EXECUTION SUMMARY ==="
Write-LogMessage "Total resources found: $($allResults.Count)"
Write-LogMessage "CSV file name: $blobName"
Write-LogMessage "Email jobs started successfully: $successfulJobs"
Write-LogMessage "Email jobs failed to start: $failedJobs"
Write-LogMessage "Dry run mode: $DryRun"
Write-LogMessage "Script completed at: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss UTC')"

# Write accumulated logs to output streams
Write-Verbose $logOutput.ToString()
Write-Output $logOutput.ToString()

# Return structured result for monitoring and job chaining
return @{
    Success = ($failedJobs -eq 0)
    TotalResourcesFound = $allResults.Count
    BlobName = $blobName
    EmailJobsStarted = $successfulJobs
    EmailJobsFailed = $failedJobs
    EmailJobs = $emailJobs
    DryRun = $DryRun
}

# Azure Automation Runbook Creation Guide

This guide provides detailed instructions for creating a new Azure Automation runbook that generates reports and triggers the universal email sender.

## Table of Contents

1. [Overview](#overview)
2. [Prerequisites](#prerequisites)
3. [Runbook Architecture](#runbook-architecture)
4. [Step-by-Step Guide](#step-by-step-guide)
5. [Universal Email Sender Integration](#universal-email-sender-integration)
6. [Testing](#testing)
7. [Deployment](#deployment)
8. [Best Practices](#best-practices)

## Overview

All reporting runbooks in this system follow a standardized pattern:

1. **Connect** to Azure using managed identity
2. **Query** Azure resources (using Azure APIs, Resource Graph, or Microsoft Graph)
3. **Process** and format the data
4. **Generate** CSV reports for email attachments
5. **Call** the `Send-UniversalReportEmail` runbook to distribute emails

The Universal Email Sender (`Send-UniversalReportEmail.ps1`) handles all email formatting and delivery using Microsoft Graph API.

## Prerequisites

### Required Permissions

The Automation Account's managed identity needs:

- **Reader** role on the scope you're querying (subscription, management group, etc.)
- **Mail.Send** permission in Microsoft Graph (for the email sender)

### Required PowerShell Modules

Ensure these modules are imported in your Automation Account:

- `Az.Accounts`
- `Az.Resources`
- `Az.Storage`
- `Az.Automation`
- Any resource-specific modules (e.g., `Az.Network`, `Az.KeyVault`, `Az.PostgreSql`)

### Automation Variables

Your runbook should read these Automation Variables (or accept them as parameters):

- `ManagedIdentityId` - The client ID of the user-assigned managed identity
- `StorageAccountName` - Name of the storage account for archiving reports
- `AutomationAccountName` - Name of the Automation Account
- `ResourceGroupName` - Resource group containing the Automation Account
- `AutomationSubscriptionId` - Subscription ID where the Automation Account resides

## Runbook Architecture

### Standard Runbook Structure

```powershell
param(
    [Parameter(Mandatory=$false)]
    [string]$ManagedIdentityId,
    
    [Parameter(Mandatory=$false)]
    [string]$StorageAccountName,
    
    [Parameter(Mandatory=$false)]
    [string]$ContainerName = "your-container-name",
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationAccountName,
    
    [Parameter(Mandatory=$false)]
    [string]$ResourceGroupName,
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationSubscriptionId
)

# Read from Automation Variables if not provided as parameters
if ([string]::IsNullOrEmpty($ManagedIdentityId)) {
    $ManagedIdentityId = Get-AutomationVariable -Name 'ManagedIdentityId'
}
# ... repeat for other variables

# 1. CONNECT TO AZURE
Connect-AzAccount -Identity -AccountId $ManagedIdentityId | Out-Null

# 2. QUERY RESOURCES
# Your resource query logic here

# 3. PROCESS DATA
# Format and group your data

# 4. GENERATE CSV FOR EMAIL ATTACHMENTS
# Create CSV reports to embed in emails

# 5. CALL UNIVERSAL EMAIL SENDER
# Trigger email distribution

# 6. RETURN SUMMARY
return @{
    Success = $true
    # ... other return values
}
```

## Step-by-Step Guide

### Step 1: Create the Runbook Script

Create a new PowerShell file in the `runbooks/` directory:

```bash
# Naming convention: Get-{ResourceType}.ps1
# Example: Get-UnusedDisks.ps1
```

Update the automation account terragrunt configuration to include the new runbook:

```hcl
inputs = {
  runbooks = [
    {
      name         = "Get-YourReport"
      description  = "Generates report of your resources"
      log_verbose  = true
      log_progress = true
      content_file = "${local.ps_runbooks_dir}/Get-YourReport.ps1"
      parameters = {
        # Only include RUNBOOK-SPECIFIC parameters here
        # Common parameters (ManagedIdentityId, StorageAccountName, etc.) are global
        Recipients   = "user1@example.com,user2@example.com"
        CcRecipients = "cc1@example.com,cc2@example.com"
      }
    }
  ]
}

### Step 2: Define Parameters and Runbook Name

**IMPORTANT**: At the very top of your script (after the header comments), define the runbook name variable:

```powershell
# Define the runbook name for dynamic variable lookup
# CRITICAL: This must match your actual runbook file name
$RunbookName = "Get-YourReport"  # Update this to match your runbook name
```

Then define your parameters:

```powershell
param(
    # Standard infrastructure parameters (read from global automation variables)
    [Parameter(Mandatory=$false)]
    [string]$ManagedIdentityId,
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationAccountName,
    
    [Parameter(Mandatory=$false)]
    [string]$ResourceGroupName,
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationSubscriptionId,
    
    # Runbook-specific parameters (read from runbook-specific automation variables)
    # Email recipient parameters (if not dynamically determined by resource tags/owners)
    [Parameter(Mandatory=$false)]
    [string]$Recipients,  # Comma-separated list of primary recipients
    
    [Parameter(Mandatory=$false)]
    [string]$CcRecipients,  # Comma-separated list of CC recipients
    
    # Add any other report-specific parameters
    [Parameter(Mandatory=$false)]
    [int]$DaysThreshold = 30  # Example: threshold for report criteria
)
```
**Configuring Parameters in Terragrunt:**

The system uses a two-tier approach for automation variables:

1. **Global Variables** (defined at the top level) - Shared by ALL runbooks:
   - `storage_account_name`
   - `automation_subscription_id`
   - Creates variables: `ManagedIdentityId`, `StorageAccountName`, `AutomationAccountName`, `ResourceGroupName`, `AutomationSubscriptionId`

2. **Runbook-Specific Variables** (defined in each runbook's parameters block):
   - Only include parameters unique to that runbook
   - Creates variables: `{RunbookName}_{ParameterName}`

```hcl
# In impl/sbx/azure/east-us/automation-account/terragrunt.hcl
inputs = {
  # Global variables - shared by all runbooks
  storage_account_name       = local.storage_account_name
  automation_subscription_id = local.subscription_id
  
  runbooks = [
    {
      name         = "Get-YourReport"
      description  = "Generates report"
      log_verbose  = true
      log_progress = true
      content_file = "${local.ps_runbooks_dir}/Get-YourReport.ps1"
      parameters = {
        # Only RUNBOOK-SPECIFIC parameters here
        # DO NOT include ManagedIdentityId, StorageAccountName, etc. (those are global)
        Recipients   = "user1@example.com,user2@example.com"
        CcRecipients = "cc1@example.com,cc2@example.com"
      }
    }
  ]
}
```

**How Variables Are Created:**
- Global: `ManagedIdentityId`, `StorageAccountName`, `AutomationAccountName`, `ResourceGroupName`, `AutomationSubscriptionId` (once, shared)
- Runbook-Specific: `Get-YourReport_Recipients`, `Get-YourReport_CcRecipients` (per runbook)

### Step 3: Initialize and Connect

```powershell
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
        "ERROR" { Write-Error $logEntry }
        "WARNING" { Write-Warning $logEntry }
        default { Write-Output $logEntry }
    }
}

# Read Automation Variables
# Common infrastructure parameters use GLOBAL variable names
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

# Runbook-specific parameters use RUNBOOK-PREFIXED variable names
# Pattern: "${RunbookName}_ParameterName"
if ([string]::IsNullOrEmpty($Recipients)) {
    $Recipients = Get-AutomationVariable -Name "${RunbookName}_Recipients"
}
if ([string]::IsNullOrEmpty($CcRecipients)) {
    $CcRecipients = Get-AutomationVariable -Name "${RunbookName}_CcRecipients"
}
# ... repeat for other runbook-specific parameters

# Connect to Azure
Write-LogMessage "Connecting to Azure with managed identity"
Connect-AzAccount -Identity -AccountId $ManagedIdentityId | Out-Null
Write-LogMessage "Successfully connected to Azure"
```

### Configure Email Recipients (Optional)

If your report sends emails to a fixed set of recipients (rather than dynamically determining them from resource tags), you should parse the recipient parameters from the terragrunt configuration:

```powershell
# Parse recipients from comma-separated strings to arrays
if ([string]::IsNullOrEmpty($ToRecipients)) {
    Write-LogMessage "No ToRecipients configured, using default: defaultemaildistro@defaultemail.com" -Level "WARNING"
    $toRecipients = @("defaultemaildistro@defaultemail.com")
} else {
    $toRecipients = $ToRecipients -split ',' | ForEach-Object { $_.Trim() }
}

if ([string]::IsNullOrEmpty($CcRecipients)) {
    $ccRecipients = @()
} else {
    $ccRecipients = $CcRecipients -split ',' | ForEach-Object { $_.Trim() }
}

Write-LogMessage "Email will be sent to: $($toRecipients -join ', ')"
if ($ccRecipients.Count -gt 0) {
    Write-LogMessage "CC: $($ccRecipients -join ', ')"
}
```



### Step 4: Query Resources

Choose the appropriate method based on your needs:

#### Option A: Using Azure Resource Graph

```powershell
$query = @"
Resources
| where type == 'microsoft.network/publicipaddresses'
| extend allocationMethod = properties.publicIPAllocationMethod
| extend applicationTag = tags['application']
| extend contactInfo = tags['contact-info']
| project subscriptionId, name, resourceGroup, location, allocationMethod, applicationTag, contactInfo
"@

$results = Search-AzGraph -Query $query -First 1000
```

#### Option B: Using Azure PowerShell Cmdlets

```powershell
$subscriptions = Get-AzSubscription
$results = @()

foreach ($subscription in $subscriptions) {
    Write-LogMessage "Processing subscription: $($subscription.Name)"
    Set-AzContext -SubscriptionId $subscription.Id | Out-Null
    
    # Get resources using specific cmdlet
    $resources = Get-AzResource -ResourceType "Microsoft.Network/publicIPAddresses"
    
    foreach ($resource in $resources) {
        $result = [PSCustomObject]@{
            SubscriptionName = $subscription.Name
            SubscriptionId = $subscription.Id
            ResourceName = $resource.Name
            ResourceGroup = $resource.ResourceGroupName
            Location = $resource.Location
            # Add more properties as needed
        }
        $results += $result
    }
}
```

#### Option C: Using Microsoft Graph API

```powershell
# Get access token for Microsoft Graph
$resourceUri = "https://graph.microsoft.com/"
$tokenAuthUri = $env:IDENTITY_ENDPOINT + "?resource=$resourceUri&api-version=2019-08-01&client_id=$ManagedIdentityId"
$headers = @{"X-IDENTITY-HEADER"=$env:IDENTITY_HEADER}

$tokenResponse = Invoke-RestMethod -Method Get -Headers $headers -Uri $tokenAuthUri
$accessToken = $tokenResponse.access_token

# Query Microsoft Graph
$graphHeaders = @{
    "Authorization" = "Bearer $accessToken"
    "Content-Type" = "application/json"
}

$uri = "https://graph.microsoft.com/v1.0/applications?`$select=displayName,appId,passwordCredentials"
$response = Invoke-RestMethod -Uri $uri -Method GET -Headers $graphHeaders

$results = $response.value
```

### Step 5: Process and Format Data

```powershell
# Process your results
$allResults = @()

foreach ($item in $results) {
    $result = [PSCustomObject]@{
        SubscriptionName = $item.subscriptionName
        ResourceName = $item.name
        ResourceGroup = $item.resourceGroup
        Location = $item.location
        ContactInfo = if ($item.contactInfo) { $item.contactInfo } else { "test@testemail.com" }
        # Add more properties
    }
    $allResults += $result
}

Write-LogMessage "Total items found: $($allResults.Count)"
```

### Step 6: Generate CSV Report for Email Attachment

```powershell
# Generate CSV for email attachment
$blobName = ""
$csvContentBase64 = ""

if ($allResults.Count -gt 0) {
    $csvData = $allResults | ConvertTo-Csv -NoTypeInformation
    $csvContent = $csvData -join [Environment]::NewLine
    
    # Convert CSV to base64 for email attachment
    $csvBytes = [System.Text.Encoding]::UTF8.GetBytes($csvContent)
    $csvContentBase64 = [System.Convert]::ToBase64String($csvBytes)
    
    # Set blob name for attachment filename
    $blobName = "your-report-$(Get-Date -Format 'yyyy-MM-dd-HHmmss').csv"
    
    Write-LogMessage "CSV report generated: $blobName"
}
```

## Universal Email Sender Integration

### Basic Email Call

```powershell
# Prepare data for email
$currentDate = Get-Date -Format "yyyy-MM-dd"

# Define recipients
$toRecipients = @("user1@example.com", "user2@example.com")
$ccRecipients = @("cc1@example.com")

# Call the Universal Email Sender
Write-LogMessage "Calling Universal Email Sender runbook"

try {
    # Set context to automation account subscription
    Set-AzContext -SubscriptionId $AutomationSubscriptionId | Out-Null
    
    $emailParams = @{
        Recipients = $toRecipients
        CcRecipients = $ccRecipients
        Subject = "Your Report - $currentDate - $($allResults.Count) Item(s) Found"
        Body = "Please see the attached report for details."
        ReportType = "Your Custom Report"
        ResourceType = "Your Resources"
        ManagedIdentityId = $ManagedIdentityId
        AttachmentContent = $csvContentBase64
        AttachmentName = $blobName
    }
    
    $job = Start-AzAutomationRunbook `
        -AutomationAccountName $AutomationAccountName `
        -ResourceGroupName $ResourceGroupName `
        -Name "Send-UniversalReportEmail" `
        -Parameters $emailParams
    
    Write-LogMessage "Email job started: $($job.JobId)"
}
catch {
    Write-LogMessage "Failed to start email job: $($_.Exception.Message)" -Level "ERROR"
}
```

### Advanced Email Call with Metadata

For formatted HTML emails with data tables, pass metadata:

```powershell
# Create JSON structure for formatted emails
$jsonOutput = @{
    reportDate = $currentDate
    reportDateTime = (Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC")
    reportType = "Your Custom Report"
    totalItems = $allResults.Count
    items = $allResults  # Your processed data
}

$jsonData = $jsonOutput | ConvertTo-Json -Depth 10

$emailParams = @{
    Recipients = $toRecipients
    CcRecipients = $ccRecipients
    Subject = "Your Report - $currentDate - $($allResults.Count) Item(s)"
    Body = "Please review the items found in your Azure environment."
    ReportType = "Your Custom Report"
    ResourceType = "Your Resources"
    ManagedIdentityId = $ManagedIdentityId
    AttachmentContent = $csvContentBase64
    AttachmentName = $blobName
    AdditionalMetadata = (@{
        reportData = $jsonData
        resourceCount = $allResults.Count
    } | ConvertTo-Json -Compress -Depth 10)
}

$job = Start-AzAutomationRunbook `
    -AutomationAccountName $AutomationAccountName `
    -ResourceGroupName $ResourceGroupName `
    -Name "Send-UniversalReportEmail" `
    -Parameters $emailParams
```

### Email Per Contact (Grouped Distribution)

For sending individualized emails to different contacts:

```powershell
# Group data by contact
$groupedByContact = $allResults | Group-Object -Property ContactInfo

foreach ($group in $groupedByContact) {
    $contactEmail = $group.Name
    $contactItems = $group.Group
    
    Write-LogMessage "Sending email to $contactEmail with $($contactItems.Count) items"
    
    # Create contact-specific JSON
    $jsonOutput = @{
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
    
    $jsonData = $jsonOutput | ConvertTo-Json -Depth 10
    
    $emailParams = @{
        Recipients = @($contactEmail)
        Subject = "Your Resources - $currentDate - $($contactItems.Count) Item(s)"
        Body = "You are receiving this email because you are listed as the contact for these resources."
        ReportType = "Your Custom Report"
        ResourceType = "Your Resources"
        ManagedIdentityId = $ManagedIdentityId
        AdditionalMetadata = (@{
            reportData = $jsonData
            resourceCount = $contactItems.Count
        } | ConvertTo-Json -Compress -Depth 10)
    }
    
    $job = Start-AzAutomationRunbook `
        -AutomationAccountName $AutomationAccountName `
        -ResourceGroupName $ResourceGroupName `
        -Name "Send-UniversalReportEmail" `
        -Parameters $emailParams
    
    # Small delay between email jobs
    Start-Sleep -Milliseconds 500
}
```

## Testing

### Local Testing

1. Create a local test script in `local-testing/`:

```powershell
# local-testing/Local-Get-YourReport.ps1

# Set variables (instead of reading from Automation Variables)
$ManagedIdentityId = "your-identity-client-id"
$AutomationAccountName = "your-automation-account"
$ResourceGroupName = "your-resource-group"
$AutomationSubscriptionId = "your-subscription-id"

# Connect using local credentials
Connect-AzAccount

# Run your report logic
# ... (copy your runbook logic here)
```

2. Run the local test script:

```bash
pwsh local-testing/Local-Get-YourReport.ps1
```

### Testing in Azure Automation

1. **Manual Test Run**: Trigger the runbook manually from the Azure Portal
2. **Check Job Output**: Review the job output and streams in the Automation Account
3. **Check Email Delivery**: Verify emails were received and CSV attachments are present

## Deployment

### Step 1: Register Runbook

Update `impl/sbx/azure/east-us/automation-account/terragrunt.hcl`:

```hcl
locals {
  ps_runbooks_dir = "${get_repo_root()}/runbooks"
}

inputs = {
  runbooks = [
    {
      name         = "Get-YourReport"
      description  = "Generates report of your resources"
      log_verbose  = true
      log_progress = true
      content_file = "${local.ps_runbooks_dir}/Get-YourReport.ps1"
      parameters = {
        # Only RUNBOOK-SPECIFIC parameters here
        # DO NOT include ManagedIdentityId, AutomationAccountName, etc. (those are global)
        Recipients = "user1@example.com,user2@example.com"
        ResourceGroupName = "resource-group-name"
        AutomationSubscriptionId = "subscription-id"
      }
    }
  ]
}
```

### Step 2: Add Schedule (Optional)

Add a `schedule` block to your runbook configuration for automated execution:

```hcl
inputs = {
  runbooks = [
    {
      name         = "Get-YourReport"
      description  = "Generates report of your resources"
      log_verbose  = true
      log_progress = true
      content_file = "${local.ps_runbooks_dir}/Get-YourReport.ps1"
      parameters = {
        ManagedIdentityId = "your-managed-identity-client-id"
        # ... other parameters
      }
      # Schedule configuration
      schedule = {
        frequency   = "Month"                     # Required: OneTime, Day, Hour, Week, Month
        interval    = 1                          # Required for recurring schedules (every X days/hours/weeks/months)
        start_time  = "2025-11-01T13:00:00Z"    # ISO 8601 format (UTC). Defaults to 5 min from now if omitted
        timezone    = "America/New_York"         # Timezone for the schedule. Defaults to "UTC"
        month_days  = [1]                       # For Month frequency: days of month (e.g., [1, 15] for 1st and 15th)
        description = "Monthly report on the 1st at 9:00 AM ET"
      }
    }
  ]
}
```

#### Schedule Configuration Options

| Parameter | Required | Description | Example Values |
|-----------|----------|-------------|----------------|
| `frequency` | Yes | How often to run | `"OneTime"`, `"Hour"`, `"Day"`, `"Week"`, `"Month"` |
| `interval` | Conditional | Repeat every X units (required for Hour, Day, Week, Month) | `1` (every day), `2` (every 2 hours), etc. |
| `start_time` | No | When to start (ISO 8601 UTC format). Defaults to 5 min from now | `"2025-11-01T13:00:00Z"` |
| `timezone` | No | Timezone for scheduling. Defaults to UTC | `"America/New_York"`, `"UTC"`, `"Europe/London"` |
| `expiry_time` | No | When to stop the schedule (ISO 8601 UTC format) | `"2026-12-31T23:59:59Z"` |
| `description` | No | Human-readable description | `"Daily report at 9 AM ET"` |
| `week_days` | Conditional | Days of week (required for Week frequency) | `["Monday", "Wednesday", "Friday"]` |
| `month_days` | Conditional | Days of month (for Month frequency, alternative to monthly_occurrence) | `[1, 15]` (1st and 15th of month) |
| `monthly_occurrence` | Conditional | Specific occurrence in month (alternative to month_days) | See below |

#### Schedule Examples

For more complex monthly schedules (e.g., "first Monday of the month"):

```hcl
schedule = {
  frequency = "Month"
  interval  = 1
  timezone  = "America/New_York"
  monthly_occurrence = {
    day        = "Monday"    # Day of week: Monday, Tuesday, etc.
    occurrence = 1           # Which occurrence: 1-5, or -1 for last
  }
}
```

**Daily at 9 AM Eastern Time:**
```hcl
schedule = {
  frequency   = "Day"
  interval    = 1
  start_time  = "2025-01-01T14:00:00Z"  # 9 AM ET = 14:00 UTC (during DST: 13:00 UTC)
  timezone    = "America/New_York"
  description = "Daily at 9 AM ET"
}
```

**Weekly on Monday, Wednesday, Friday:**
```hcl
schedule = {
  frequency   = "Week"
  interval    = 1
  week_days   = ["Monday", "Wednesday", "Friday"]
  start_time  = "2025-01-01T14:00:00Z"
  timezone    = "America/New_York"
  description = "Three times per week at 9 AM ET"
}
```

**Monthly on the 1st and 15th:**
```hcl
schedule = {
  frequency   = "Month"
  interval    = 1
  month_days  = [1, 15]
  start_time  = "2025-01-01T14:00:00Z"
  timezone    = "America/New_York"
  description = "Twice monthly on 1st and 15th at 9 AM ET"
}
```

**Last Friday of each month:**
```hcl
schedule = {
  frequency   = "Month"
  interval    = 1
  timezone    = "America/New_York"
  monthly_occurrence = {
    day        = "Friday"
    occurrence = -1  # Last occurrence
  }
  description = "Last Friday of each month"
}
```



## Best Practices

### Error Handling

```powershell
# Wrap critical sections in try-catch
try {
    $results = Get-AzResource -ResourceType "YourResourceType"
}
catch {
    Write-LogMessage "Failed to get resources: $($_.Exception.Message)" -Level "ERROR"
    return @{
        Success = $false
        Error = $_.Exception.Message
    }
}
```

### Logging

- Use `Write-LogMessage` consistently for all output
- Include timestamps in log messages
- Log start and end of major operations
- Log counts and summaries


### Data Privacy

- Never log sensitive data (credentials, secrets, keys)
- Be cautious about logging email addresses or personal information
- Use generic contact information as fallback

### Idempotency

- Design runbooks to be safely re-runnable
- Use timestamps in blob names to avoid overwrites
- Check for existing resources before creating them

### Return Values

Always return a hashtable with execution summary:

```powershell
return @{
    Success = $true
    TotalItemsFound = $allResults.Count
    Recipients = $allRecipients
    EmailJobsStarted = $successCount
    EmailJobsFailed = $failedCount
    BlobName = $blobName
}
```

## Example: Complete Boilerplate Template

See `runbooks/Template-NewReport.ps1` for a complete boilerplate template you can use as a starting point for your custom runbook.

## Troubleshooting

### Common Issues

| Issue | Solution |
|-------|----------|
| Authentication failed | Verify managed identity has required permissions |
| Module not found | Import required modules in Automation Account |
| Email not sent | Check Send-UniversalReportEmail job output |
| CSV attachment missing | Check base64 encoding in runbook output |
| Resource query timeout | Reduce query scope or use pagination |

### Debugging Tips

1. **Enable verbose logging**: Set `$VerbosePreference = 'Continue'`
2. **Check job streams**: Review all output streams in Azure Portal
3. **Test locally first**: Use local testing scripts before deploying
4. **Start simple**: Begin with a basic query, then add complexity
5. **Check permissions**: Verify all RBAC assignments are correct

## Additional Resources

- [Azure Automation Documentation](https://docs.microsoft.com/en-us/azure/automation/)
- [Microsoft Graph API Reference](https://docs.microsoft.com/en-us/graph/api/overview)
- [Azure Resource Graph](https://docs.microsoft.com/en-us/azure/governance/resource-graph/)
- See existing runbooks in `runbooks/` directory for real-world examples

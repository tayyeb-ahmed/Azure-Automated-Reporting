# Local-Test-KeyVaultAccessPolicies.ps1
# LOCAL TESTING VERSION: This script generates a report of all Key Vaults using access policies for SPECIFIC TEST subscriptions

param(
    [Parameter(Mandatory=$false)]
    [string]$OutputPath = ".\TEST-keyvault-access-policies-report.csv",
    
    [Parameter(Mandatory=$false)]
    [string]$JsonOutputPath = ".\TEST-keyvault-access-policies-report.json",
    
    [Parameter(Mandatory=$false)]
    [switch]$ShowProgress = $true,
    
    [Parameter(Mandatory=$false)]
    [string]$TenantId = "",
    
    [Parameter(Mandatory=$true)]
    [string[]]$TestSubscriptionIds,  # Array of specific subscription IDs to test
    
    [Parameter(Mandatory=$false)]
    [switch]$SkipEmailGrouping = $false  # Skip email grouping for simple CSV output
)

# Initialize
$ErrorActionPreference = "Continue"
Write-Host "=== LOCAL TESTING: Key Vault Access Policies Report (TEST MODE) ===" -ForegroundColor Green
Write-Host "Output CSV: $OutputPath" -ForegroundColor Yellow
Write-Host "Output JSON: $JsonOutputPath" -ForegroundColor Yellow
Write-Host "TEST MODE: Limited to subscriptions: $($TestSubscriptionIds -join ', ')" -ForegroundColor Yellow
Write-Host ""

# Validate test subscriptions
if ($TestSubscriptionIds.Count -eq 0) {
    Write-Error "No test subscription IDs provided. Please specify subscription IDs to test."
    Write-Host "Example usage: -TestSubscriptionIds @('subscription-id-1', 'subscription-id-2')" -ForegroundColor Yellow
    exit 1
}

# Connect to Azure interactively
Write-Host "Connecting to Azure..." -ForegroundColor Cyan
try {
    if ($TenantId) {
        Connect-AzAccount -TenantId $TenantId | Out-Null
    } else {
        Connect-AzAccount | Out-Null
    }
    Write-Host "✓ Successfully connected to Azure" -ForegroundColor Green
} catch {
    Write-Error "Failed to connect to Azure: $($_.Exception.Message)"
    exit 1
}

# Build subscription filter for Resource Graph query
$subscriptionFilter = "| where subscriptionId in~ (" + ($TestSubscriptionIds | ForEach-Object { "'$_'" }) -join ", " + ")"

# Query Azure Resource Graph for Key Vaults with access policies in TEST subscriptions only
Write-Host "Querying Azure Resource Graph for Key Vaults with access policies in test subscriptions..." -ForegroundColor Cyan

$query = @"
resources
| where type == "microsoft.keyvault/vaults"
$subscriptionFilter
| where isnotnull(properties.accessPolicies) and array_length(properties.accessPolicies) > 0
| extend KeyVaultName = name
| extend AccessPoliciesCount = array_length(properties.accessPolicies)
| extend ApplicationTag = tags.application
| extend ContactInfoTag = tags["contact-info"]
| extend EnableRbacAuthorization = properties.enableRbacAuthorization
| join kind=leftouter (
    resourcecontainers
    | where type == 'microsoft.resources/subscriptions'
    | project subscriptionId, subscriptionName = name
) on subscriptionId
| project subscriptionName, subscriptionId, KeyVaultName, resourceGroup, location, AccessPoliciesCount, EnableRbacAuthorization, ApplicationTag, ContactInfoTag
| order by subscriptionId asc, KeyVaultName asc
"@

try {
    $results = Search-AzGraph -Query $query -First 1000
    Write-Host "✓ Found $($results.Count) Key Vaults with access policies in test subscriptions" -ForegroundColor Green
}
catch {
    Write-Error "Error querying Resource Graph: $($_.Exception.Message)"
    exit 1
}

# Store all results for CSV output
$allResults = @()
$ownerGroups = @{}

foreach ($kv in $results) {
    if ($ShowProgress) {
        Write-Host "Processing Key Vault: $($kv.KeyVaultName) in $($kv.subscriptionName)" -ForegroundColor Gray
    }
    
    # Create result object for CSV
    $result = [PSCustomObject]@{
        SubscriptionName = $kv.subscriptionName
        SubscriptionId = $kv.subscriptionId
        KeyVaultName = $kv.KeyVaultName
        ResourceGroup = $kv.resourceGroup
        Location = $kv.location
        AccessPoliciesCount = $kv.AccessPoliciesCount
        EnableRbacAuthorization = if ($kv.EnableRbacAuthorization) { "Yes" } else { "No" }
        ApplicationTag = if ($kv.ApplicationTag) { $kv.ApplicationTag } else { "Not Specified" }
        ContactInfo = if ($kv.ContactInfoTag) { $kv.ContactInfoTag } else { "Not Specified" }
        RecommendedAction = "Consider migrating to RBAC for better security and management"
        TestMode = "YES"
    }
    
    $allResults += $result
    
    # Group by contact for JSON output (unless skipped)
    if (-not $SkipEmailGrouping) {
        $contactEmail = if ($kv.ContactInfoTag) { $kv.ContactInfoTag.ToLower() } else { "no-contact-specified" }
        
        if (-not $ownerGroups.ContainsKey($contactEmail)) {
            $ownerGroups[$contactEmail] = @{
                name = if ($contactEmail -eq "no-contact-specified") { "No Contact Specified" } else { $contactEmail.Split('@')[0] }
                keyVaults = @()
            }
        }
        
        $ownerGroups[$contactEmail].keyVaults += @{
            SubscriptionName = $kv.subscriptionName
            KeyVaultName = $kv.KeyVaultName
            ResourceGroup = $kv.resourceGroup
            Location = $kv.location
            AccessPoliciesCount = $kv.AccessPoliciesCount
            RBACEnabled = if ($kv.EnableRbacAuthorization) { "Yes" } else { "No" }
            Application = if ($kv.ApplicationTag) { $kv.ApplicationTag } else { "Not Specified" }
            Action = "Migrate to RBAC"
        }
    }
}

# Results summary
Write-Host ""
Write-Host "=== TEST RESULTS SUMMARY ===" -ForegroundColor Green
Write-Host "Test Mode: YES" -ForegroundColor Yellow
Write-Host "Test Subscriptions: $($TestSubscriptionIds -join ', ')" -ForegroundColor White
Write-Host "Total Key Vaults with access policies: $($allResults.Count)" -ForegroundColor White
if (-not $SkipEmailGrouping) {
    Write-Host "Unique contacts found: $($ownerGroups.Count)" -ForegroundColor White
}

# Export to CSV
if ($allResults.Count -gt 0) {
    try {
        $allResults | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
        Write-Host "✓ TEST CSV report saved to: $OutputPath" -ForegroundColor Green
    }
    catch {
        Write-Error "Failed to save CSV report: $($_.Exception.Message)"
    }
    
    # Export to JSON (if email grouping is enabled)
    if (-not $SkipEmailGrouping) {
        $jsonOutput = @{
            reportDate = (Get-Date).ToString('yyyy-MM-dd')
            reportDateTime = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
            testMode = $true
            testSubscriptions = $TestSubscriptionIds
            totalKeyVaults = $allResults.Count
            totalUniqueContacts = $ownerGroups.Count
            contacts = $ownerGroups
        }
        
        try {
            $jsonOutput | ConvertTo-Json -Depth 10 | Out-File -FilePath $JsonOutputPath -Encoding UTF8
            Write-Host "✓ TEST JSON report saved to: $JsonOutputPath" -ForegroundColor Green
        }
        catch {
            Write-Error "Failed to save JSON report: $($_.Exception.Message)"
        }
        
        # Display summary by contact
        Write-Host ""
        Write-Host "=== CONTACT SUMMARY ===" -ForegroundColor Green
        foreach ($email in $ownerGroups.Keys) {
            $contactData = $ownerGroups[$email]
            Write-Host "$($contactData.name) ($email): $($contactData.keyVaults.Count) Key Vault(s)" -ForegroundColor White
        }
    }
    
    # Display Key Vaults that need attention
    Write-Host ""
    Write-Host "=== KEY VAULTS REQUIRING RBAC MIGRATION ===" -ForegroundColor Yellow
    foreach ($kv in $allResults) {
        $status = if ($kv.EnableRbacAuthorization -eq "Yes") { "✓ RBAC Enabled" } else { "⚠️  Access Policies Only" }
        Write-Host "$($kv.KeyVaultName) ($($kv.SubscriptionName)) - $status" -ForegroundColor $(if ($kv.EnableRbacAuthorization -eq "Yes") { "Green" } else { "Yellow" })
    }
    
    # Test email grouping simulation
    if (-not $SkipEmailGrouping) {
        Write-Host ""
        Write-Host "=== EMAIL SIMULATION ===" -ForegroundColor Cyan
        Write-Host "If this were production, emails would be sent to:" -ForegroundColor White
        foreach ($email in $ownerGroups.Keys) {
            $contactData = $ownerGroups[$email]
            Write-Host "  📧 $email - $($contactData.keyVaults.Count) Key Vault(s)" -ForegroundColor Cyan
        }
    }
}
else {
    Write-Host "✓ No Key Vaults with access policies found in test subscriptions" -ForegroundColor Green
    
    # Create empty CSV with headers
    $emptyResult = [PSCustomObject]@{
        SubscriptionName = ""
        SubscriptionId = ""
        KeyVaultName = ""
        ResourceGroup = ""
        Location = ""
        AccessPoliciesCount = ""
        EnableRbacAuthorization = ""
        ApplicationTag = ""
        ContactInfo = ""
        RecommendedAction = ""
        TestMode = "YES"
    }
    $emptyResult | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
    Write-Host "✓ Empty TEST CSV report saved to: $OutputPath" -ForegroundColor Green
}

Write-Host ""
Write-Host "=== TEST SCRIPT COMPLETED ===" -ForegroundColor Green
Write-Host "Test Mode: YES" -ForegroundColor Yellow
Write-Host "Test Subscriptions: $($TestSubscriptionIds -join ', ')" -ForegroundColor White
Write-Host "Script completed at: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor White

# Return summary for monitoring
return @{
    Success = $true
    TestMode = $true
    TestSubscriptions = $TestSubscriptionIds
    TotalKeyVaults = $allResults.Count
    TotalContacts = if ($SkipEmailGrouping) { 0 } else { $ownerGroups.Count }
}

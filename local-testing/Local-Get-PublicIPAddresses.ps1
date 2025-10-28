# Local-Get-PublicIPAddresses.ps1
# LOCAL TESTING VERSION: This script generates a report of all public IP addresses across subscriptions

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
    [switch]$SkipEmailGrouping = $false  # Skip email grouping for simple CSV output
)

# Initialize
$ErrorActionPreference = "Continue"
Write-Host "=== LOCAL TESTING: Public IP Addresses Report ===" -ForegroundColor Green
Write-Host "Output CSV: $OutputPath" -ForegroundColor Yellow
Write-Host "Output JSON: $JsonOutputPath" -ForegroundColor Yellow
if ($SubscriptionIds.Count -gt 0) {
    Write-Host "Limited to subscriptions: $($SubscriptionIds -join ', ')" -ForegroundColor Yellow
}
Write-Host ""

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

# Build subscription filter for Resource Graph query if specific subscriptions are provided
$subscriptionFilter = ""
if ($SubscriptionIds.Count -gt 0) {
    $subscriptionFilter = "| where subscriptionId in~ (" + ($SubscriptionIds | ForEach-Object { "'$_'" }) -join ", " + ")"
}

# Query Azure Resource Graph for public IP addresses
Write-Host "Querying Azure Resource Graph for public IP addresses..." -ForegroundColor Cyan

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
    Write-Host "✓ Found $($results.Count) public IP addresses" -ForegroundColor Green
}
catch {
    Write-Error "Error querying Resource Graph: $($_.Exception.Message)"
    exit 1
}

# Store all results for CSV output
$allResults = @()
$ownerGroups = @{}

foreach ($ip in $results) {
    if ($ShowProgress) {
        Write-Host "Processing Public IP: $($ip.PublicIPName) in $($ip.subscriptionName)" -ForegroundColor Gray
    }
    
    # Create result object for CSV
    $result = [PSCustomObject]@{
        SubscriptionName = $ip.subscriptionName
        SubscriptionId = $ip.subscriptionId
        PublicIPName = $ip.PublicIPName
        PublicIP = if ($ip.PublicIP) { $ip.PublicIP } else { "Not Assigned" }
        ResourceGroup = $ip.resourceGroup
        Location = $ip.location
        AllocationMethod = $ip.AllocationMethod
        ApplicationTag = if ($ip.ApplicationTag) { $ip.ApplicationTag } else { "Not Specified" }
        ContactInfo = if ($ip.ContactInfoTag) { $ip.ContactInfoTag } else { "Not Specified" }
    }
    
    $allResults += $result
    
    # Group by contact for JSON output (unless skipped)
    if (-not $SkipEmailGrouping) {
        $contactEmail = if ($ip.ContactInfoTag) { $ip.ContactInfoTag.ToLower() } else { "no-contact-specified" }
        
        if (-not $ownerGroups.ContainsKey($contactEmail)) {
            $ownerGroups[$contactEmail] = @{
                name = if ($contactEmail -eq "no-contact-specified") { "No Contact Specified" } else { $contactEmail.Split('@')[0] }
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
}

# Results summary
Write-Host ""
Write-Host "=== RESULTS SUMMARY ===" -ForegroundColor Green
Write-Host "Total public IP addresses: $($allResults.Count)" -ForegroundColor White
if (-not $SkipEmailGrouping) {
    Write-Host "Unique contacts found: $($ownerGroups.Count)" -ForegroundColor White
}

# Export to CSV
if ($allResults.Count -gt 0) {
    try {
        $allResults | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
        Write-Host "✓ CSV report saved to: $OutputPath" -ForegroundColor Green
    }
    catch {
        Write-Error "Failed to save CSV report: $($_.Exception.Message)"
    }
    
    # Export to JSON (if email grouping is enabled)
    if (-not $SkipEmailGrouping) {
        $jsonOutput = @{
            reportDate = (Get-Date).ToString('yyyy-MM-dd')
            reportDateTime = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
            totalPublicIPs = $allResults.Count
            totalUniqueContacts = $ownerGroups.Count
            subscriptionFilter = if ($SubscriptionIds.Count -gt 0) { $SubscriptionIds } else { "All accessible subscriptions" }
            contacts = $ownerGroups
        }
        
        try {
            $jsonOutput | ConvertTo-Json -Depth 10 | Out-File -FilePath $JsonOutputPath -Encoding UTF8
            Write-Host "✓ JSON report saved to: $JsonOutputPath" -ForegroundColor Green
        }
        catch {
            Write-Error "Failed to save JSON report: $($_.Exception.Message)"
        }
        
        # Display summary by contact
        Write-Host ""
        Write-Host "=== CONTACT SUMMARY ===" -ForegroundColor Green
        foreach ($email in $ownerGroups.Keys) {
            $contactData = $ownerGroups[$email]
            Write-Host "$($contactData.name) ($email): $($contactData.publicIPs.Count) public IP(s)" -ForegroundColor White
        }
    }
    
    # Display Public IPs by status
    Write-Host ""
    Write-Host "=== PUBLIC IP ADDRESSES FOUND ===" -ForegroundColor Green
    $assignedCount = 0
    $unassignedCount = 0
    
    foreach ($ip in $allResults) {
        $status = if ($ip.PublicIP -eq "Not Assigned") { 
            $unassignedCount++
            "⚠️  Not Assigned" 
        } else { 
            $assignedCount++
            "✓ Assigned ($($ip.PublicIP))" 
        }
        
        $color = if ($ip.PublicIP -eq "Not Assigned") { "Yellow" } else { "Green" }
        Write-Host "$($ip.PublicIPName) ($($ip.SubscriptionName)) - $status" -ForegroundColor $color
    }
    
    Write-Host ""
    Write-Host "=== IP ASSIGNMENT SUMMARY ===" -ForegroundColor Green
    Write-Host "Assigned IPs: $assignedCount" -ForegroundColor Green
    Write-Host "Unassigned IPs: $unassignedCount" -ForegroundColor $(if ($unassignedCount -gt 0) { "Yellow" } else { "Green" })
    
    if ($unassignedCount -gt 0) {
        Write-Host ""
        Write-Host "💡 Consider reviewing unassigned public IPs for potential cost savings" -ForegroundColor Yellow
    }
}
else {
    Write-Host "✓ No public IP addresses found" -ForegroundColor Green
    
    # Create empty CSV with headers
    $emptyResult = [PSCustomObject]@{
        SubscriptionName = ""
        SubscriptionId = ""
        PublicIPName = ""
        PublicIP = ""
        ResourceGroup = ""
        Location = ""
        AllocationMethod = ""
        ApplicationTag = ""
        ContactInfo = ""
    }
    $emptyResult | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
    Write-Host "✓ Empty CSV report saved to: $OutputPath" -ForegroundColor Green
}

Write-Host ""
Write-Host "=== SCRIPT COMPLETED ===" -ForegroundColor Green
Write-Host "Script completed at: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor White

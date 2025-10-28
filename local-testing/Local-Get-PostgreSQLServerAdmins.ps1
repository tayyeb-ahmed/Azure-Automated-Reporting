# Local-Get-PostgreSQLServerAdmins.ps1
# LOCAL TESTING VERSION: This script generates a report of all Flexible PostgreSQL servers across subscriptions with their EntraID administrators and Application tag

# Parameters
param(
    [Parameter(Mandatory=$false)]
    [string]$OutputPath = ".\postgresql-server-admins-report.csv",
    
    [Parameter(Mandatory=$false)]
    [string]$JsonOutputPath = ".\postgresql-server-admins-report.json",
    
    [Parameter(Mandatory=$false)]
    [switch]$ShowProgress = $true,
    
    [Parameter(Mandatory=$false)]
    [string]$TenantId = "",
    
    [Parameter(Mandatory=$false)]
    [string[]]$SubscriptionIds = @(),  # Optional: limit to specific subscriptions
    
    [Parameter(Mandatory=$false)]
    [switch]$IncludeAllServers = $false  # Include servers without EntraID auth
)

# Initialize
$ErrorActionPreference = "Continue"
Write-Host "=== LOCAL TESTING: PostgreSQL Server Admins Report ===" -ForegroundColor Green
Write-Host "Output CSV: $OutputPath" -ForegroundColor Yellow
Write-Host "Output JSON: $JsonOutputPath" -ForegroundColor Yellow
if ($SubscriptionIds.Count -gt 0) {
    Write-Host "Limited to subscriptions: $($SubscriptionIds -join ', ')" -ForegroundColor Yellow
}
if ($IncludeAllServers) {
    Write-Host "Including servers without EntraID authentication" -ForegroundColor Yellow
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

# Array to store results
$results = @()

# Get subscriptions to process
if ($SubscriptionIds.Count -gt 0) {
    $subscriptions = @()
    foreach ($subId in $SubscriptionIds) {
        try {
            $sub = Get-AzSubscription -SubscriptionId $subId
            $subscriptions += $sub
        }
        catch {
            Write-Warning "Could not access subscription $subId : $($_.Exception.Message)"
        }
    }
} else {
    # Get all subscriptions the user has access to
    $tenantId = (Get-AzContext).Tenant.Id
    Write-Host "Retrieving subscriptions in tenant: $tenantId" -ForegroundColor Cyan
    $subscriptions = Get-AzSubscription -TenantId $tenantId
}

Write-Host "✓ Found $($subscriptions.Count) accessible subscription(s)" -ForegroundColor Green

foreach ($subscription in $subscriptions) {
    # Set the current subscription context
    if ($ShowProgress) {
        Write-Host "Processing subscription: $($subscription.Name) ($($subscription.Id))" -ForegroundColor Cyan
    }
    
    try {
        Set-AzContext -Subscription $subscription.Id | Out-Null
    }
    catch {
        Write-Warning "Failed to set context for subscription $($subscription.Name): $($_.Exception.Message)"
        continue
    }
    
    # Get all flexible PostgreSQL servers in this subscription
    $pgServers = Get-AzResource -ResourceType "Microsoft.DBforPostgreSQL/flexibleServers"
    
    if ($pgServers -and $pgServers.Count -gt 0) {
        if ($ShowProgress) {
            Write-Host "  Found $($pgServers.Count) PostgreSQL server(s)" -ForegroundColor Gray
        }
        
        foreach ($server in $pgServers) {
            if ($ShowProgress) {
                Write-Host "    Processing server: $($server.Name)" -ForegroundColor Gray
            }
            
            # Get application tag and contact-info tag if they exist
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
            
            # Get server administrators
            $addToReport = $true
            $administrators = @()
            try {
                # Using REST API to get administrators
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
                    # Skip servers that return a 400 error (not using EntraID authentication)
                    if ($response.StatusCode -eq 400) {
                        if ($IncludeAllServers) {
                            $administrators += "PostgreSQL authentication only"
                        } else {
                            if ($ShowProgress) {
                                Write-Host "      Skipping server (status code $($response.StatusCode)) - likely using PostgreSQL authentication only" -ForegroundColor Gray
                            }
                            $addToReport = $false
                        }
                    } else {
                        Write-Warning "Unexpected status code $($response.StatusCode) for server $($server.Name)"
                        if ($IncludeAllServers) {
                            $administrators += "Error retrieving administrators"
                        } else {
                            $addToReport = $false
                        }
                    }
                }
            }
            catch {
                Write-Warning "Error retrieving administrators for $($server.Name): $($_.Exception.Message)"
                if ($IncludeAllServers) {
                    $administrators += "Error retrieving administrators"
                } else {
                    $addToReport = $false
                }
            }
            
            # Add servers to the report based on criteria
            if ($addToReport) {
                # Create result object
                $result = [PSCustomObject]@{
                    SubscriptionId = $subscription.Id
                    SubscriptionName = $subscription.Name
                    ResourceGroup = $server.ResourceGroupName
                    ServerName = $server.Name
                    ResourceId = $server.ResourceId
                    Location = $server.Location
                    Application = $applicationTag
                    Administrators = ($administrators -join '; ')
                    ContactInfo = $contactInfoTag
                }
                
                $results += $result
                
                if ($ShowProgress) {
                    Write-Host "      ✓ Added to report: $($administrators -join '; ')" -ForegroundColor Green
                }
            }
        }
    } else {
        if ($ShowProgress) {
            Write-Host "  No PostgreSQL servers found in subscription $($subscription.Name)" -ForegroundColor Gray
        }
    }
}

# Results summary
Write-Host ""
Write-Host "=== RESULTS SUMMARY ===" -ForegroundColor Green
Write-Host "Total subscriptions processed: $($subscriptions.Count)" -ForegroundColor White
Write-Host "PostgreSQL servers found: $($results.Count)" -ForegroundColor White

# Export to CSV
if ($results.Count -gt 0) {
    try {
        $results | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
        Write-Host "✓ CSV report saved to: $OutputPath" -ForegroundColor Green
    }
    catch {
        Write-Error "Failed to save CSV report: $($_.Exception.Message)"
    }
    
    # Create JSON structure grouped by contact info
    $contactGroups = @{}
    
    foreach ($result in $results) {
        $contactEmail = if ($result.ContactInfo) { $result.ContactInfo.ToLower() } else { "no-contact-specified" }
        
        if (-not $contactGroups.ContainsKey($contactEmail)) {
            $contactGroups[$contactEmail] = @{
                name = if ($contactEmail -eq "no-contact-specified") { "No Contact Specified" } else { $contactEmail.Split('@')[0] }
                servers = @()
            }
        }
        
        $contactGroups[$contactEmail].servers += @{
            SubscriptionName = $result.SubscriptionName
            ServerName = $result.ServerName
            ResourceGroup = $result.ResourceGroup
            Location = $result.Location
            Application = $result.Application
            Administrators = $result.Administrators
        }
    }
    
    # Export to JSON
    $jsonOutput = @{
        reportDate = (Get-Date).ToString('yyyy-MM-dd')
        reportDateTime = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        totalServers = $results.Count
        totalUniqueContacts = $contactGroups.Count
        subscriptionFilter = if ($SubscriptionIds.Count -gt 0) { $SubscriptionIds } else { "All accessible subscriptions" }
        includeAllServers = $IncludeAllServers
        contacts = $contactGroups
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
    foreach ($email in $contactGroups.Keys) {
        $contactData = $contactGroups[$email]
        Write-Host "$($contactData.name) ($email): $($contactData.servers.Count) server(s)" -ForegroundColor White
    }
    
    # Display servers and their admin status
    Write-Host ""
    Write-Host "=== POSTGRESQL SERVERS FOUND ===" -ForegroundColor Green
    foreach ($server in $results) {
        $adminStatus = if ($server.Administrators -eq "No EntraID administrators found") { 
            "⚠️  No EntraID Admins" 
        } elseif ($server.Administrators -eq "PostgreSQL authentication only") { 
            "ℹ️  PostgreSQL Auth Only" 
        } elseif ($server.Administrators -eq "Error retrieving administrators") { 
            "❌ Error" 
        } else { 
            "✓ EntraID Configured" 
        }
        
        $color = switch ($adminStatus) {
            "✓ EntraID Configured" { "Green" }
            "⚠️  No EntraID Admins" { "Yellow" }
            "ℹ️  PostgreSQL Auth Only" { "Cyan" }
            "❌ Error" { "Red" }
            default { "White" }
        }
        
        Write-Host "$($server.ServerName) ($($server.SubscriptionName)) - $adminStatus" -ForegroundColor $color
    }
}
else {
    Write-Host "✓ No PostgreSQL servers found in any subscription" -ForegroundColor Green
    
    # Create empty CSV with headers
    $emptyResult = [PSCustomObject]@{
        SubscriptionId = ""
        SubscriptionName = ""
        ResourceGroup = ""
        ServerName = ""
        ResourceId = ""
        Location = ""
        Application = ""
        Administrators = ""
        ContactInfo = ""
    }
    $emptyResult | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
    Write-Host "✓ Empty CSV report saved to: $OutputPath" -ForegroundColor Green
}

Write-Host ""
Write-Host "=== SCRIPT COMPLETED ===" -ForegroundColor Green
Write-Host "Script completed at: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor White

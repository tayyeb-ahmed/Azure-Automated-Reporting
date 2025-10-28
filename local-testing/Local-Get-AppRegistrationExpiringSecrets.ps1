# Local-Get-AppRegistrationExpiringSecrets.ps1
# LOCAL TESTING VERSION: This script generates a report of all app registrations with secrets that are expiring within 60 days or already expired

# Parameters
param(
    [Parameter(Mandatory=$false)]
    [int]$ExpiryThresholdDays = 60,
    
    [Parameter(Mandatory=$false)]
    [string]$OutputPath = ".\app-registration-secrets-report.csv",
    
    [Parameter(Mandatory=$false)]
    [string]$JsonOutputPath = ".\app-registration-secrets-report.json",
    
    [Parameter(Mandatory=$false)]
    [switch]$ShowProgress = $true,
    
    [Parameter(Mandatory=$false)]
    [string]$TenantId = ""
)

# Initialize
$ErrorActionPreference = "Continue"
Write-Host "=== LOCAL TESTING: App Registration Expiring Secrets Report ===" -ForegroundColor Green
Write-Host "Output CSV: $OutputPath" -ForegroundColor Yellow
Write-Host "Output JSON: $JsonOutputPath" -ForegroundColor Yellow
Write-Host "Expiry Threshold: $ExpiryThresholdDays days" -ForegroundColor Yellow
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

# Calculate the threshold date for secrets expiry
$thresholdDate = (Get-Date).AddDays($ExpiryThresholdDays)
Write-Host "Checking for secrets expiring before: $($thresholdDate.ToString('yyyy-MM-dd'))" -ForegroundColor Yellow

# Array to store results
$results = @()

# Get current tenant ID
$tenantId = (Get-AzContext).Tenant.Id
Write-Host "Retrieving app registrations in tenant: $tenantId" -ForegroundColor Cyan

# Get all app registrations from Microsoft Graph API
Write-Host "Retrieving app registrations via Microsoft Graph API..." -ForegroundColor Cyan

try {
    # Get access token for Microsoft Graph
    Write-Host "Getting Microsoft Graph access token..." -ForegroundColor Gray
    $token = $null
    try {
        $token = (Get-AzAccessToken -ResourceUrl "https://graph.microsoft.com/").Token
        Write-Host "✓ Successfully acquired Graph token" -ForegroundColor Green
    }
    catch {
        Write-Error "Error getting Graph token: $($_.Exception.Message)"
        Write-Error "This may be a permissions issue. Ensure you have Application.Read.All permission."
        exit 1
    }
    
    # Get all app registrations directly
    $uri = "https://graph.microsoft.com/beta/applications?`$select=id,appId,displayName"
    $allApplications = @()
    $pageCount = 0
    
    do {
        $pageCount++
        if ($ShowProgress) {
            Write-Host "Requesting applications page $pageCount..." -ForegroundColor Gray
        }
        
        try {
            $response = Invoke-RestMethod -Uri $uri -Headers @{Authorization = "Bearer $token"} -Method Get
            if ($ShowProgress) {
                Write-Host "  Retrieved $($response.value.Count) applications in this page" -ForegroundColor Gray
            }
            $allApplications += $response.value
            $uri = $response.'@odata.nextLink'
        }
        catch {
            Write-Error "Error retrieving applications: $($_.Exception.Message)"
            $statusCode = $_.Exception.Response.StatusCode.value__
            Write-Error "Status code: $statusCode"
            
            if ($statusCode -eq 401 -or $statusCode -eq 403) {
                Write-Error "Permission denied when accessing Microsoft Graph API. Ensure you have 'Application.Read.All' permission."
            }
            exit 1
        }
    } while ($uri)
    
    Write-Host "✓ Found $($allApplications.Count) applications" -ForegroundColor Green
    
    # Progress counter
    $processedCount = 0
    
    # Iterate through applications and check their credentials
    foreach ($app in $allApplications) {
        $processedCount++
        if ($ShowProgress -and ($processedCount % 10 -eq 0 -or $processedCount -eq $allApplications.Count)) {
            Write-Host "Processing application $processedCount of $($allApplications.Count): $($app.displayName)" -ForegroundColor Gray
        }
        
        # Get the credentials for this application
        $credentialsUri = "https://graph.microsoft.com/beta/applications/$($app.id)/passwordCredentials"
        $keyCredentialsUri = "https://graph.microsoft.com/beta/applications/$($app.id)/keyCredentials"
        
        $passwordCredentials = @()
        $keyCredentials = @()
        $hasExpiringSecrets = $false
        $secretsInfo = @()
        
        # Get password credentials
        try {
            $passwordResponse = Invoke-RestMethod -Uri $credentialsUri -Headers @{Authorization = "Bearer $token"} -Method Get
            $passwordCredentials = $passwordResponse.value
        }
        catch {
            Write-Warning "Error retrieving password credentials for $($app.displayName): $($_.Exception.Message)"
        }
        
        # Get key credentials
        try {
            $keyResponse = Invoke-RestMethod -Uri $keyCredentialsUri -Headers @{Authorization = "Bearer $token"} -Method Get
            $keyCredentials = $keyResponse.value
        }
        catch {
            Write-Warning "Error retrieving key credentials for $($app.displayName): $($_.Exception.Message)"
        }
        
        # Check password credentials (client secrets)
        foreach ($secret in $passwordCredentials) {
            $expiryDate = [DateTime]$secret.endDateTime
            $daysUntilExpiry = ($expiryDate - (Get-Date)).Days
            
            if ($expiryDate -lt (Get-Date)) {
                $status = "Expired"
                $hasExpiringSecrets = $true
                $secretsInfo += "Secret (ID: $($secret.keyId)) - $status on $($expiryDate.ToString('yyyy-MM-dd'))"
            }
            elseif ($expiryDate -lt $thresholdDate) {
                $status = "Expires in $daysUntilExpiry days"
                $hasExpiringSecrets = $true
                $secretsInfo += "Secret (ID: $($secret.keyId)) - $status on $($expiryDate.ToString('yyyy-MM-dd'))"
            }
        }
        
        # Check certificate credentials
        foreach ($cert in $keyCredentials) {
            $expiryDate = [DateTime]$cert.endDateTime
            $daysUntilExpiry = ($expiryDate - (Get-Date)).Days
            
            if ($expiryDate -lt (Get-Date)) {
                $status = "Expired"
                $hasExpiringSecrets = $true
                $secretsInfo += "Certificate (ID: $($cert.keyId)) - $status on $($expiryDate.ToString('yyyy-MM-dd'))"
            }
            elseif ($expiryDate -lt $thresholdDate) {
                $status = "Expires in $daysUntilExpiry days"
                $hasExpiringSecrets = $true
                $secretsInfo += "Certificate (ID: $($cert.keyId)) - $status on $($expiryDate.ToString('yyyy-MM-dd'))"
            }
        }
        
        # Only add applications with expiring/expired secrets to the results
        if ($hasExpiringSecrets) {
            # Get owners with their names and email addresses
            $ownerNames = @()
            $ownerEmails = @()
            $ownersUri = "https://graph.microsoft.com/v1.0/applications/$($app.id)/owners?`$select=displayName,mail,userPrincipalName"
            
            try {
                $ownersResponse = Invoke-RestMethod -Uri $ownersUri -Headers @{Authorization = "Bearer $token"} -Method Get
                foreach ($owner in $ownersResponse.value) {
                    $ownerNames += $owner.displayName
                    
                    # Use mail if available, otherwise use userPrincipalName
                    if (-not [string]::IsNullOrEmpty($owner.mail)) {
                        $ownerEmails += $owner.mail
                    }
                    elseif (-not [string]::IsNullOrEmpty($owner.userPrincipalName)) {
                        $ownerEmails += $owner.userPrincipalName
                    }
                    else {
                        $ownerEmails += "No email found"
                    }
                }
                
                if ($ownerNames.Count -eq 0) {
                    $ownerNames += "No owners found"
                    $ownerEmails += "No owner emails found"
                }
            }
            catch {
                Write-Warning "Error retrieving owners for $($app.displayName): $($_.Exception.Message)"
                $ownerNames += "Error retrieving owners"
                $ownerEmails += "Error retrieving owner emails"
            }
            
            # Create result object
            $result = [PSCustomObject]@{
                AppDisplayName = $app.displayName
                AppId = $app.appId
                ObjectId = $app.id
                SecretsStatus = ($secretsInfo -join '; ')
                Owners = ($ownerNames -join '; ')
                ContactInfo = ($ownerEmails -join '; ')
            }
            
            $results += $result
            
            if ($ShowProgress) {
                Write-Host "  ⚠️  Found expiring secrets in: $($app.displayName)" -ForegroundColor Yellow
            }
        }
    }
}
catch {
    Write-Error "Error accessing Microsoft Graph API: $($_.Exception.Message)"
    exit 1
}

# Results summary
Write-Host ""
Write-Host "=== RESULTS SUMMARY ===" -ForegroundColor Green
Write-Host "Total app registrations found: $($allApplications.Count)" -ForegroundColor White
Write-Host "App registrations with expiring/expired secrets: $($results.Count)" -ForegroundColor $(if ($results.Count -gt 0) { "Yellow" } else { "Green" })
Write-Host "Threshold date used: $($thresholdDate.ToString('yyyy-MM-dd'))" -ForegroundColor White
Write-Host "Current date: $((Get-Date).ToString('yyyy-MM-dd'))" -ForegroundColor White

# Export to CSV
if ($results.Count -gt 0) {
    try {
        $results | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
        Write-Host "✓ CSV report saved to: $OutputPath" -ForegroundColor Green
    }
    catch {
        Write-Error "Failed to save CSV report: $($_.Exception.Message)"
    }
    
    # Create owner-grouped structure for JSON output (similar to production script)
    $ownerGroups = @{}
    
    foreach ($result in $results) {
        # Handle orphaned app registrations (no owners found)
        if ([string]::IsNullOrEmpty($result.ContactInfo) -or 
            $result.ContactInfo -eq "No owner emails found" -or 
            $result.ContactInfo -eq "Error retrieving owner emails" -or
            $result.Owners -eq "No owners found" -or
            $result.Owners -eq "Error retrieving owners") {
            
            # Group orphaned apps
            $fallbackEmail = "orphaned-apps"
            
            if (-not $ownerGroups.ContainsKey($fallbackEmail)) {
                $ownerGroups[$fallbackEmail] = @{
                    ownerName = "Orphaned App Registrations"
                    appRegistrations = @()
                }
            }
            
            $ownerGroups[$fallbackEmail].appRegistrations += @{
                appDisplayName = $result.AppDisplayName
                appId = $result.AppId
                objectId = $result.ObjectId
                secretsStatus = $result.SecretsStatus
                allOwners = @("No owners found")
                allOwnerEmails = @("No owner emails found")
                isOrphaned = $true
            }
        }
        else {
            # Handle app registrations with valid owners
            $emails = $result.ContactInfo -split '; ' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' -and $_ -ne 'No owner emails found' }
            $owners = $result.Owners -split '; ' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' -and $_ -ne 'No owners found' }
            
            for ($i = 0; $i -lt $emails.Count; $i++) {
                $email = $emails[$i].ToLower()
                $ownerName = if ($i -lt $owners.Count) { $owners[$i] } else { $email }
                
                if (-not $ownerGroups.ContainsKey($email)) {
                    $ownerGroups[$email] = @{
                        ownerName = $ownerName
                        appRegistrations = @()
                    }
                }
                
                $ownerGroups[$email].appRegistrations += @{
                    appDisplayName = $result.AppDisplayName
                    appId = $result.AppId
                    objectId = $result.ObjectId
                    secretsStatus = $result.SecretsStatus
                    allOwners = $owners
                    allOwnerEmails = $emails
                    isOrphaned = $false
                }
            }
        }
    }
    
    # Create final JSON structure
    $jsonOutput = @{
        reportDate = (Get-Date).ToString('yyyy-MM-dd')
        reportDateTime = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss UTC')
        totalAppRegistrations = $results.Count
        totalUniqueOwners = $ownerGroups.Count
        owners = $ownerGroups
    }
    
    # Export to JSON
    try {
        $jsonOutput | ConvertTo-Json -Depth 10 | Out-File -FilePath $JsonOutputPath -Encoding UTF8
        Write-Host "✓ JSON report saved to: $JsonOutputPath" -ForegroundColor Green
    }
    catch {
        Write-Error "Failed to save JSON report: $($_.Exception.Message)"
    }
    
    # Display summary by owner
    Write-Host ""
    Write-Host "=== OWNER SUMMARY ===" -ForegroundColor Green
    foreach ($email in $ownerGroups.Keys) {
        $ownerData = $ownerGroups[$email]
        Write-Host "$($ownerData.ownerName) ($email): $($ownerData.appRegistrations.Count) app(s)" -ForegroundColor White
    }
}
else {
    Write-Host "✓ No app registrations with expiring or expired secrets found" -ForegroundColor Green
    
    # Create empty CSV with headers
    $emptyResult = [PSCustomObject]@{
        AppDisplayName = ""
        AppId = ""
        ObjectId = ""
        SecretsStatus = ""
        Owners = ""
        ContactInfo = ""
    }
    $emptyResult | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
    Write-Host "✓ Empty CSV report saved to: $OutputPath" -ForegroundColor Green
}

Write-Host ""
Write-Host "=== SCRIPT COMPLETED ===" -ForegroundColor Green
Write-Host "Script completed at: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor White

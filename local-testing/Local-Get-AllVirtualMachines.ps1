# Local-Get-AllVirtualMachines.ps1
# LOCAL TESTING VERSION: This script generates a report of all Virtual Machines across subscriptions, including VM Scale Set instances

param(
    [Parameter(Mandatory=$false)]
    [string]$OutputPath = ".\virtual-machines-report.csv",
    
    [Parameter(Mandatory=$false)]
    [string]$JsonOutputPath = ".\virtual-machines-report.json",
    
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
Write-Host "=== LOCAL TESTING: Virtual Machines Report ===" -ForegroundColor Green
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

# Array to store results
$allResults = @()
$ownerGroups = @{}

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

# Function to extract tag value safely
function Get-TagValue {
    param(
        [hashtable]$Tags,
        [string]$TagName,
        [string]$DefaultValue = "none"
    )
    
    if ($Tags -and $Tags.ContainsKey($TagName)) {
        return $Tags[$TagName]
    }
    return $DefaultValue
}

# Function to get VM hostname/computer name
function Get-VMHostname {
    param(
        [string]$VMName,
        [string]$ResourceGroupName
    )
    
    try {
        # Get VM details to access OS profile
        $vm = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName
        
        # Try to get hostname from OS profile
        if ($vm.OSProfile -and $vm.OSProfile.ComputerName) {
            return $vm.OSProfile.ComputerName
        }
        
        # If no computer name found, return the VM resource name as fallback
        return $VMName
    }
    catch {
        # If we can't retrieve hostname, return the VM name as fallback
        return $VMName
    }
}

# Function to get VMSS instance hostname
function Get-VMSSInstanceHostname {
    param(
        [string]$VMSSName,
        [string]$ResourceGroupName,
        [string]$InstanceId
    )
    
    try {
        $vmssInstance = Get-AzVmssVM -ResourceGroupName $ResourceGroupName -VMScaleSetName $VMSSName -InstanceId $InstanceId
        
        # Try to get hostname from OS profile
        if ($vmssInstance.OSProfile -and $vmssInstance.OSProfile.ComputerName) {
            return $vmssInstance.OSProfile.ComputerName
        }
        
        # If no specific hostname, generate based on VMSS naming pattern
        # VMSS instances typically follow a pattern like vmssname000000, vmssname000001, etc.
        $paddedInstanceId = $InstanceId.ToString().PadLeft(6, '0')
        return "$VMSSName$paddedInstanceId"
    }
    catch {
        # If we can't retrieve hostname, return constructed name as fallback
        return "$VMSSName-$InstanceId"
    }
}

# Function to get private and public IP addresses for a VM
function Get-VMIPAddresses {
    param(
        [string]$VMName,
        [string]$ResourceGroupName
    )
    
    try {
        $vm = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName
        $privateIPs = @()
        $publicIPs = @()
        
        foreach ($nicRef in $vm.NetworkProfile.NetworkInterfaces) {
            $nicId = $nicRef.Id
            $nicName = $nicId.Split('/')[-1]
            $nicRG = $nicId.Split('/')[4]
            
            try {
                $nic = Get-AzNetworkInterface -ResourceGroupName $nicRG -Name $nicName
                foreach ($ipConfig in $nic.IpConfigurations) {
                    if ($ipConfig.PrivateIpAddress) {
                        $privateIPs += $ipConfig.PrivateIpAddress
                    }
                    
                    # Check for public IP
                    if ($ipConfig.PublicIpAddress) {
                        $publicIpId = $ipConfig.PublicIpAddress.Id
                        $publicIpName = $publicIpId.Split('/')[-1]
                        $publicIpRG = $publicIpId.Split('/')[4]
                        
                        try {
                            $publicIp = Get-AzPublicIpAddress -ResourceGroupName $publicIpRG -Name $publicIpName -ErrorAction Stop
                            if ($publicIp.IpAddress -and $publicIp.IpAddress -ne "Not Assigned") {
                                $publicIPs += $publicIp.IpAddress
                            }
                        }
                        catch {
                            # Public IP resource doesn't exist or can't be accessed - this is common and not an error
                            if ($ShowProgress) {
                                Write-Host "      Note: Public IP $publicIpName not found or not accessible" -ForegroundColor Gray
                            }
                        }
                    }
                }
            }
            catch {
                Write-Warning "Could not retrieve NIC details for $nicName : $($_.Exception.Message)"
            }
        }
        
        return @{
            PrivateIPs = if ($privateIPs.Count -gt 0) { ($privateIPs -join '; ') } else { "Unable to retrieve" }
            PublicIPs = if ($publicIPs.Count -gt 0) { ($publicIPs -join '; ') } else { "none" }
        }
    }
    catch {
        Write-Warning "Could not retrieve IP addresses for VM $VMName : $($_.Exception.Message)"
        return @{
            PrivateIPs = "Unable to retrieve"
            PublicIPs = "none"
        }
    }
}

# Function to get private and public IP addresses for VMSS instance
function Get-VMSSInstanceIPAddresses {
    param(
        [string]$VMSSName,
        [string]$ResourceGroupName,
        [string]$InstanceId
    )
    
    try {
        $privateIPs = @()
        $publicIPs = @()
        $vmssNics = Get-AzNetworkInterface -ResourceGroupName $ResourceGroupName -VirtualMachineScaleSetName $VMSSName -VirtualMachineIndex $InstanceId
        
        foreach ($nic in $vmssNics) {
            foreach ($ipConfig in $nic.IpConfigurations) {
                if ($ipConfig.PrivateIpAddress) {
                    $privateIPs += $ipConfig.PrivateIpAddress
                }
                
                # Check for public IP
                if ($ipConfig.PublicIpAddress) {
                    $publicIpId = $ipConfig.PublicIpAddress.Id
                    $publicIpName = $publicIpId.Split('/')[-1]
                    $publicIpRG = $publicIpId.Split('/')[4]
                    
                    try {
                        $publicIp = Get-AzPublicIpAddress -ResourceGroupName $publicIpRG -Name $publicIpName -ErrorAction Stop
                        if ($publicIp.IpAddress -and $publicIp.IpAddress -ne "Not Assigned") {
                            $publicIPs += $publicIp.IpAddress
                        }
                    }
                    catch {
                        # Public IP resource doesn't exist or can't be accessed - this is common and not an error
                        if ($ShowProgress) {
                            Write-Host "        Note: Public IP $publicIpName not found or not accessible" -ForegroundColor Gray
                        }
                    }
                }
            }
        }
        
        return @{
            PrivateIPs = if ($privateIPs.Count -gt 0) { ($privateIPs -join '; ') } else { "Unable to retrieve" }
            PublicIPs = if ($publicIPs.Count -gt 0) { ($publicIPs -join '; ') } else { "none" }
        }
    }
    catch {
        Write-Warning "Could not retrieve IP addresses for VMSS instance $VMSSName-$InstanceId : $($_.Exception.Message)"
        return @{
            PrivateIPs = "Unable to retrieve"
            PublicIPs = "none"
        }
    }
}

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
    
    # Get all regular VMs in this subscription
    if ($ShowProgress) {
        Write-Host "  Retrieving regular VMs..." -ForegroundColor Gray
    }
    
    try {
        $vms = Get-AzVM
        
        if ($vms -and $vms.Count -gt 0) {
            if ($ShowProgress) {
                Write-Host "  Found $($vms.Count) regular VM(s)" -ForegroundColor Gray
            }
            
            foreach ($vm in $vms) {
                if ($ShowProgress) {
                    Write-Host "    Processing VM: $($vm.Name)" -ForegroundColor Gray
                }
                
                # Get private and public IP addresses
                $ipAddresses = Get-VMIPAddresses -VMName $vm.Name -ResourceGroupName $vm.ResourceGroupName
                
                # Get hostname/computer name
                $hostname = Get-VMHostname -VMName $vm.Name -ResourceGroupName $vm.ResourceGroupName
                
                # Extract tag values
                $appOwner = Get-TagValue -Tags $vm.Tags -TagName "resource-owner"
                $contactInfo = Get-TagValue -Tags $vm.Tags -TagName "contact-info"
                $application = Get-TagValue -Tags $vm.Tags -TagName "application"
                
                # Convert tags to string representation
                $tagsString = if ($vm.Tags) {
                    ($vm.Tags.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; '
                } else {
                    "No tags"
                }
                
                # Create result object
                $result = [PSCustomObject]@{
                    VMName = $vm.Name
                    Hostname = $hostname
                    ResourceGroup = $vm.ResourceGroupName
                    SubscriptionId = $subscription.Id
                    SubscriptionName = $subscription.Name
                    AppOwner = $appOwner
                    ContactInfo = $contactInfo
                    Application = $application
                    PrivateIPAddress = $ipAddresses.PrivateIPs
                    PublicIPAddress = $ipAddresses.PublicIPs
                    VMSize = $vm.HardwareProfile.VmSize
                    OSType = $vm.StorageProfile.OsDisk.OsType
                    Location = $vm.Location
                    VMType = "Regular VM"
                    Tags = $tagsString
                }
                
                $allResults += $result
                
                # Group by contact for JSON output (unless skipped)
                if (-not $SkipEmailGrouping) {
                    $contactEmail = if ($contactInfo -ne "none") { $contactInfo.ToLower() } else { "no-contact-specified" }
                    
                    if (-not $ownerGroups.ContainsKey($contactEmail)) {
                        $ownerGroups[$contactEmail] = @{
                            name = if ($contactEmail -eq "no-contact-specified") { "No Contact Specified" } else { $contactEmail.Split('@')[0] }
                            virtualMachines = @()
                        }
                    }
                    
                    $ownerGroups[$contactEmail].virtualMachines += @{
                        VMName = $vm.Name
                        Hostname = $hostname
                        ResourceGroup = $vm.ResourceGroupName
                        SubscriptionName = $subscription.Name
                        AppOwner = $appOwner
                        Application = $application
                        PrivateIPAddress = $ipAddresses.PrivateIPs
                        PublicIPAddress = $ipAddresses.PublicIPs
                        VMSize = $vm.HardwareProfile.VmSize
                        OSType = $vm.StorageProfile.OsDisk.OsType
                        VMType = "Regular VM"
                        Location = $vm.Location
                    }
                }
            }
        } else {
            if ($ShowProgress) {
                Write-Host "  No regular VMs found in subscription $($subscription.Name)" -ForegroundColor Gray
            }
        }
    }
    catch {
        Write-Warning "Error retrieving regular VMs from subscription $($subscription.Name): $($_.Exception.Message)"
    }
    
    # Get all VM Scale Sets in this subscription
    if ($ShowProgress) {
        Write-Host "  Retrieving VM Scale Sets..." -ForegroundColor Gray
    }
    
    try {
        $vmssList = Get-AzVmss
        
        if ($vmssList -and $vmssList.Count -gt 0) {
            if ($ShowProgress) {
                Write-Host "  Found $($vmssList.Count) VM Scale Set(s)" -ForegroundColor Gray
            }
            
            foreach ($vmss in $vmssList) {
                if ($ShowProgress) {
                    Write-Host "    Processing VMSS: $($vmss.Name)" -ForegroundColor Gray
                }
                
                # Get VMSS instances
                try {
                    $vmssInstances = Get-AzVmssVM -ResourceGroupName $vmss.ResourceGroupName -VMScaleSetName $vmss.Name
                    
                    if ($vmssInstances) {
                        if ($ShowProgress) {
                            Write-Host "      Found $($vmssInstances.Count) instance(s)" -ForegroundColor Gray
                        }
                        
                        foreach ($instance in $vmssInstances) {
                            # Get private and public IP addresses for this instance
                            $ipAddresses = Get-VMSSInstanceIPAddresses -VMSSName $vmss.Name -ResourceGroupName $vmss.ResourceGroupName -InstanceId $instance.InstanceId
                            
                            # Get hostname for this instance
                            $hostname = Get-VMSSInstanceHostname -VMSSName $vmss.Name -ResourceGroupName $vmss.ResourceGroupName -InstanceId $instance.InstanceId
                            
                            # Extract tag values from VMSS (instances inherit VMSS tags)
                            $appOwner = Get-TagValue -Tags $vmss.Tags -TagName "resource-owner"
                            $contactInfo = Get-TagValue -Tags $vmss.Tags -TagName "contact-info"
                            $application = Get-TagValue -Tags $vmss.Tags -TagName "application"
                            
                            # Convert tags to string representation
                            $tagsString = if ($vmss.Tags) {
                                ($vmss.Tags.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; '
                            } else {
                                "No tags"
                            }
                            
                            # Create result object
                            $result = [PSCustomObject]@{
                                VMName = "$($vmss.Name)_$($instance.InstanceId)"
                                Hostname = $hostname
                                ResourceGroup = $vmss.ResourceGroupName
                                SubscriptionId = $subscription.Id
                                SubscriptionName = $subscription.Name
                                AppOwner = $appOwner
                                ContactInfo = $contactInfo
                                Application = $application
                                PrivateIPAddress = $ipAddresses.PrivateIPs
                                PublicIPAddress = $ipAddresses.PublicIPs
                                VMSize = $vmss.Sku.Name
                                OSType = if ($vmss.VirtualMachineProfile.StorageProfile.OsDisk.OsType) { $vmss.VirtualMachineProfile.StorageProfile.OsDisk.OsType } else { "Unknown" }
                                Location = $vmss.Location
                                VMType = "VMSS Instance"
                                Tags = $tagsString
                            }
                            
                            $allResults += $result
                            
                            # Group by contact for JSON output (unless skipped)
                            if (-not $SkipEmailGrouping) {
                                $contactEmail = if ($contactInfo -ne "none") { $contactInfo.ToLower() } else { "no-contact-specified" }
                                
                                if (-not $ownerGroups.ContainsKey($contactEmail)) {
                                    $ownerGroups[$contactEmail] = @{
                                        name = if ($contactEmail -eq "no-contact-specified") { "No Contact Specified" } else { $contactEmail.Split('@')[0] }
                                        virtualMachines = @()
                                    }
                                }
                                
                                $ownerGroups[$contactEmail].virtualMachines += @{
                                    VMName = "$($vmss.Name)_$($instance.InstanceId)"
                                    Hostname = $hostname
                                    ResourceGroup = $vmss.ResourceGroupName
                                    SubscriptionName = $subscription.Name
                                    AppOwner = $appOwner
                                    Application = $application
                                    PrivateIPAddress = $ipAddresses.PrivateIPs
                                    PublicIPAddress = $ipAddresses.PublicIPs
                                    VMSize = $vmss.Sku.Name
                                    OSType = if ($vmss.VirtualMachineProfile.StorageProfile.OsDisk.OsType) { $vmss.VirtualMachineProfile.StorageProfile.OsDisk.OsType } else { "Unknown" }
                                    VMType = "VMSS Instance"
                                    Location = $vmss.Location
                                }
                            }
                        }
                    }
                }
                catch {
                    Write-Warning "Error retrieving instances for VMSS $($vmss.Name): $($_.Exception.Message)"
                }
            }
        } else {
            if ($ShowProgress) {
                Write-Host "  No VM Scale Sets found in subscription $($subscription.Name)" -ForegroundColor Gray
            }
        }
    }
    catch {
        Write-Warning "Error retrieving VM Scale Sets from subscription $($subscription.Name): $($_.Exception.Message)"
    }
    
    # Get all Azure Arc machines in this subscription
    if ($ShowProgress) {
        Write-Host "  Retrieving Azure Arc machines..." -ForegroundColor Gray
    }
    
    try {
        $arcMachines = Get-AzResource -ResourceType "Microsoft.HybridCompute/machines"
        
        if ($arcMachines -and $arcMachines.Count -gt 0) {
            if ($ShowProgress) {
                Write-Host "  Found $($arcMachines.Count) Azure Arc machine(s)" -ForegroundColor Gray
            }
            
            foreach ($arcMachine in $arcMachines) {
                if ($ShowProgress) {
                    Write-Host "    Processing Arc machine: $($arcMachine.Name)" -ForegroundColor Gray
                }
                
                # Get detailed Arc machine information
                try {
                    $arcDetails = Get-AzResource -ResourceId $arcMachine.ResourceId
                    
                    # Extract tag values
                    $appOwner = Get-TagValue -Tags $arcMachine.Tags -TagName "resource-owner"
                    $contactInfo = Get-TagValue -Tags $arcMachine.Tags -TagName "contact-info"
                    $application = Get-TagValue -Tags $arcMachine.Tags -TagName "application"
                    
                    # Convert tags to string representation
                    $tagsString = if ($arcMachine.Tags) {
                        ($arcMachine.Tags.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; '
                    } else {
                        "No tags"
                    }
                    
                    # Extract properties from Arc machine
                    $osType = if ($arcDetails.Properties.osType) { $arcDetails.Properties.osType } else { "Unknown" }
                    $machineFqdn = if ($arcDetails.Properties.machineFqdn) { $arcDetails.Properties.machineFqdn } else { $arcMachine.Name }
                    $privateLinkScopeResourceId = if ($arcDetails.Properties.privateLinkScopeResourceId) { "Connected" } else { "Not Connected" }
                    
                    # For Arc machines, we don't have traditional VM size, so we'll use the agent version or status
                    $vmSize = if ($arcDetails.Properties.agentVersion) { "Arc Agent: $($arcDetails.Properties.agentVersion)" } else { "Arc Machine" }
                    
                    # Arc machines don't have traditional private/public IPs in the same way, but may have network info
                    $privateIP = "Arc Machine (Hybrid)"
                    $publicIP = "none"
                    
                    # Create result object
                    $result = [PSCustomObject]@{
                        VMName = $arcMachine.Name
                        Hostname = $machineFqdn
                        ResourceGroup = $arcMachine.ResourceGroupName
                        SubscriptionId = $subscription.Id
                        SubscriptionName = $subscription.Name
                        AppOwner = $appOwner
                        ContactInfo = $contactInfo
                        Application = $application
                        PrivateIPAddress = $privateIP
                        PublicIPAddress = $publicIP
                        VMSize = $vmSize
                        OSType = $osType
                        Location = $arcMachine.Location
                        VMType = "Azure Arc"
                        Tags = $tagsString
                    }
                    
                    $allResults += $result
                    
                    # Group by contact for JSON output (unless skipped)
                    if (-not $SkipEmailGrouping) {
                        $contactEmail = if ($contactInfo -ne "none") { $contactInfo.ToLower() } else { "no-contact-specified" }
                        
                        if (-not $ownerGroups.ContainsKey($contactEmail)) {
                            $ownerGroups[$contactEmail] = @{
                                name = if ($contactEmail -eq "no-contact-specified") { "No Contact Specified" } else { $contactEmail.Split('@')[0] }
                                virtualMachines = @()
                            }
                        }
                        
                        $ownerGroups[$contactEmail].virtualMachines += @{
                            VMName = $arcMachine.Name
                            Hostname = $machineFqdn
                            ResourceGroup = $arcMachine.ResourceGroupName
                            SubscriptionName = $subscription.Name
                            AppOwner = $appOwner
                            Application = $application
                            PrivateIPAddress = $privateIP
                            PublicIPAddress = $publicIP
                            VMSize = $vmSize
                            OSType = $osType
                            VMType = "Azure Arc"
                            Location = $arcMachine.Location
                        }
                    }
                }
                catch {
                    Write-Warning "Error retrieving details for Arc machine $($arcMachine.Name): $($_.Exception.Message)"
                }
            }
        } else {
            if ($ShowProgress) {
                Write-Host "  No Azure Arc machines found in subscription $($subscription.Name)" -ForegroundColor Gray
            }
        }
    }
    catch {
        Write-Warning "Error retrieving Azure Arc machines from subscription $($subscription.Name): $($_.Exception.Message)"
    }
}

# Results summary
Write-Host ""
Write-Host "=== RESULTS SUMMARY ===" -ForegroundColor Green
Write-Host "Total subscriptions processed: $($subscriptions.Count)" -ForegroundColor White
Write-Host "Total virtual machines found: $($allResults.Count)" -ForegroundColor White

# Count by VM type
$regularVMs = ($allResults | Where-Object { $_.VMType -eq "Regular VM" }).Count
$vmssInstances = ($allResults | Where-Object { $_.VMType -eq "VMSS Instance" }).Count
$arcMachines = ($allResults | Where-Object { $_.VMType -eq "Azure Arc" }).Count

Write-Host "  Regular VMs: $regularVMs" -ForegroundColor White
Write-Host "  VMSS Instances: $vmssInstances" -ForegroundColor White
Write-Host "  Azure Arc Machines: $arcMachines" -ForegroundColor White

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
            totalVMs = $allResults.Count
            regularVMs = $regularVMs
            vmssInstances = $vmssInstances
            arcMachines = $arcMachines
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
            Write-Host "$($contactData.name) ($email): $($contactData.virtualMachines.Count) VM(s)" -ForegroundColor White
        }
    }
    
    # Display VMs by subscription
    Write-Host ""
    Write-Host "=== VIRTUAL MACHINES BY SUBSCRIPTION ===" -ForegroundColor Green
    $groupedBySubscription = $allResults | Group-Object SubscriptionName
    foreach ($group in $groupedBySubscription) {
        Write-Host "$($group.Name): $($group.Count) VM(s)" -ForegroundColor White
        $regularCount = ($group.Group | Where-Object { $_.VMType -eq "Regular VM" }).Count
        $vmssCount = ($group.Group | Where-Object { $_.VMType -eq "VMSS Instance" }).Count
        $arcCount = ($group.Group | Where-Object { $_.VMType -eq "Azure Arc" }).Count
        Write-Host "  Regular VMs: $regularCount, VMSS Instances: $vmssCount, Azure Arc: $arcCount" -ForegroundColor Gray
    }
    
    # Display VMs by OS Type
    Write-Host ""
    Write-Host "=== VIRTUAL MACHINES BY OS TYPE ===" -ForegroundColor Green
    $groupedByOS = $allResults | Group-Object OSType
    foreach ($group in $groupedByOS) {
        Write-Host "$($group.Name): $($group.Count) VM(s)" -ForegroundColor White
    }
    
    # Display VMs without contact info
    $noContactVMs = $allResults | Where-Object { $_.ContactInfo -eq "none" }
    if ($noContactVMs.Count -gt 0) {
        Write-Host ""
        Write-Host "=== VMs WITHOUT CONTACT INFO ===" -ForegroundColor Yellow
        Write-Host "Found $($noContactVMs.Count) VM(s) without contact-info tag:" -ForegroundColor Yellow
        foreach ($vm in $noContactVMs | Select-Object -First 10) {
            Write-Host "  $($vm.VMName) ($($vm.SubscriptionName))" -ForegroundColor Yellow
        }
        if ($noContactVMs.Count -gt 10) {
            Write-Host "  ... and $($noContactVMs.Count - 10) more" -ForegroundColor Yellow
        }
    }
}
else {
    Write-Host "✓ No virtual machines found in any subscription" -ForegroundColor Green
    
    # Create empty CSV with headers
    $emptyResult = [PSCustomObject]@{
        VMName = ""
        Hostname = ""
        ResourceGroup = ""
        SubscriptionId = ""
        SubscriptionName = ""
        AppOwner = ""
        ContactInfo = ""
        Application = ""
        PrivateIPAddress = ""
        PublicIPAddress = ""
        VMSize = ""
        OSType = ""
        Location = ""
        VMType = ""
        Tags = ""
    }
    $emptyResult | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
    Write-Host "✓ Empty CSV report saved to: $OutputPath" -ForegroundColor Green
}

Write-Host ""
Write-Host "=== SCRIPT COMPLETED ===" -ForegroundColor Green
Write-Host "Script completed at: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor White

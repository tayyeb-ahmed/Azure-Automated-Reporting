# Get-AllVirtualMachines.ps1
# Generates a comprehensive report of all virtual machines across Azure subscriptions
# Includes regular VMs and VM Scale Set instances
# Sends the report via the Send-UniversalReportEmail runbook with CSV attachment

param(
    [Parameter(Mandatory=$false)]
    [string]$ManagedIdentityId,
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationAccountName,
    
    [Parameter(Mandatory=$false)]
    [string]$ResourceGroupName,
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationSubscriptionId,
    
    [Parameter(Mandatory=$false)]
    [string[]]$Recipients,
    
    [Parameter(Mandatory=$false)]
    [string]$CcRecipients
)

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
# Runbook-specific parameters use runbook-prefixed variable names (e.g., "RunbookName_ParameterName")
if ([string]::IsNullOrEmpty($Recipients)) {
    $Recipients = Get-AutomationVariable -Name "Get-AllVirtualMachines_Recipients"
}
if ([string]::IsNullOrEmpty($CcRecipients)) {
    $CcRecipients = Get-AutomationVariable -Name "Get-AllVirtualMachines_CcRecipients"
}

# Initialize logging
$ErrorActionPreference = "Continue"
$logOutput = New-Object System.Text.StringBuilder

# Logs messages with timestamps to both console and a string builder for final output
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

# Extracts a tag value from a resource's tags hashtable with fallback to default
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

# Retrieves the actual computer name from a VM's OS profile
# Falls back to the VM resource name if the computer name is unavailable
function Get-VMHostname {
    param(
        [string]$VMName,
        [string]$ResourceGroupName
    )
    
    try {
        $vm = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName
        if ($vm.OSProfile -and $vm.OSProfile.ComputerName) {
            return $vm.OSProfile.ComputerName
        }
        return $VMName
    }
    catch {
        return $VMName
    }
}

# Retrieves the computer name for a specific VM Scale Set instance
# Generates a formatted name based on the VMSS name and instance ID if unavailable
function Get-VMSSInstanceHostname {
    param(
        [string]$VMSSName,
        [string]$ResourceGroupName,
        [string]$InstanceId
    )
    
    try {
        $vmssInstance = Get-AzVmssVM -ResourceGroupName $ResourceGroupName -VMScaleSetName $VMSSName -InstanceId $InstanceId
        if ($vmssInstance.OSProfile -and $vmssInstance.OSProfile.ComputerName) {
            return $vmssInstance.OSProfile.ComputerName
        }
        # Format as VMSSName + zero-padded instance ID (e.g., vmss000001)
        $paddedInstanceId = $InstanceId.ToString().PadLeft(6, '0')
        return "$VMSSName$paddedInstanceId"
    }
    catch {
        return "$VMSSName-$InstanceId"
    }
}

# Retrieves all private and public IP addresses assigned to a VM
# Iterates through network interfaces and their IP configurations
function Get-VMIPAddresses {
    param(
        [string]$VMName,
        [string]$ResourceGroupName
    )
    
    try {
        $vm = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName
        $privateIPs = @()
        $publicIPs = @()
        
        # Parse NIC resource ID to extract name and resource group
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
                    
                    # Retrieve public IP address if one is assigned to this IP configuration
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
                            # Public IP resource may not exist or may not be accessible
                        }
                    }
                }
            }
            catch {
                Write-LogMessage "Could not retrieve NIC details for $nicName : $($_.Exception.Message)" -Level "WARNING"
            }
        }
        
        return @{
            PrivateIPs = if ($privateIPs.Count -gt 0) { ($privateIPs -join '; ') } else { "Unable to retrieve" }
            PublicIPs = if ($publicIPs.Count -gt 0) { ($publicIPs -join '; ') } else { "none" }
        }
    }
    catch {
        Write-LogMessage "Could not retrieve IP addresses for VM $VMName : $($_.Exception.Message)" -Level "WARNING"
        return @{
            PrivateIPs = "Unable to retrieve"
            PublicIPs = "none"
        }
    }
}

# Retrieves IP addresses for a specific VM Scale Set instance
# Uses VMSS-specific cmdlets to query network interfaces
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
                        # Public IP not found - this is common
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
        Write-LogMessage "Could not retrieve IP addresses for VMSS instance $VMSSName-$InstanceId : $($_.Exception.Message)" -Level "WARNING"
        return @{
            PrivateIPs = "Unable to retrieve"
            PublicIPs = "none"
        }
    }
}

# Main execution starts here
# Authenticate to Azure using the automation account's managed identity
Write-LogMessage "Connecting to Azure with managed identity"
if ([string]::IsNullOrEmpty($ManagedIdentityId)) {
    Connect-AzAccount -Identity | Out-Null
} else {
    Connect-AzAccount -Identity -AccountId $ManagedIdentityId | Out-Null
}

# Set Azure context to the subscription containing the automation account as a default starting point
Write-LogMessage "Setting context to automation account subscription: $AutomationSubscriptionId"
try {
    Set-AzContext -SubscriptionId $AutomationSubscriptionId | Out-Null
    $currentContext = Get-AzContext
    Write-LogMessage "Successfully set context to: $($currentContext.Subscription.Name)"
}
catch {
    Write-LogMessage "Failed to set automation subscription context: $($_.Exception.Message)" -Level "ERROR"
}

# Initialize results collection
$allResults = @()

# Retrieve all subscriptions accessible to the managed identity
Write-LogMessage "Getting all subscriptions"
try {
    $subscriptions = Get-AzSubscription
    Write-LogMessage "Found $($subscriptions.Count) subscriptions to process"
}
catch {
    Write-LogMessage "Error getting subscriptions: $($_.Exception.Message)" -Level "ERROR"
    return @{
        Success = $false
        Error = "Failed to get subscriptions: $($_.Exception.Message)"
    }
}

# Iterate through each subscription to query VMs and VMSS instances
foreach ($subscription in $subscriptions) {
    Write-LogMessage "Processing subscription: $($subscription.Name) ($($subscription.Id))"
    
    # Switch context to the target subscription for querying resources
    try {
        Set-AzContext -Subscription $subscription.Id | Out-Null
    }
    catch {
        Write-LogMessage "Failed to set context for subscription $($subscription.Name): $($_.Exception.Message)" -Level "WARNING"
        continue
    }
    
    # Query regular Azure VMs (not scale sets or Arc)
    Write-LogMessage "  Retrieving regular VMs..."
    try {
        $vms = Get-AzVM
        
        if ($vms -and $vms.Count -gt 0) {
            Write-LogMessage "  Found $($vms.Count) regular VM(s)"
            
            foreach ($vm in $vms) {
                Write-LogMessage "    Processing VM: $($vm.Name)"
                
                $ipAddresses = Get-VMIPAddresses -VMName $vm.Name -ResourceGroupName $vm.ResourceGroupName
                $hostname = Get-VMHostname -VMName $vm.Name -ResourceGroupName $vm.ResourceGroupName
                
                # Extract relevant tags for ownership and application identification
                $appOwner = Get-TagValue -Tags $vm.Tags -TagName "resource-owner"
                $contactInfo = Get-TagValue -Tags $vm.Tags -TagName "contact-info"
                $application = Get-TagValue -Tags $vm.Tags -TagName "application"
                
                # Convert all tags to a readable string format for the report
                $tagsString = if ($vm.Tags) {
                    ($vm.Tags.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; '
                } else {
                    "No tags"
                }
                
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
            }
        } else {
            Write-LogMessage "  No regular VMs found in subscription $($subscription.Name)"
        }
    }
    catch {
        Write-LogMessage "Error retrieving regular VMs from subscription $($subscription.Name): $($_.Exception.Message)" -Level "WARNING"
    }
    
    # Query VM Scale Sets and their individual instances
    Write-LogMessage "  Retrieving VM Scale Sets..."
    try {
        $vmssList = Get-AzVmss
        
        if ($vmssList -and $vmssList.Count -gt 0) {
            Write-LogMessage "  Found $($vmssList.Count) VM Scale Set(s)"
            
            foreach ($vmss in $vmssList) {
                Write-LogMessage "    Processing VMSS: $($vmss.Name)"
                
                try {
                    $vmssInstances = Get-AzVmssVM -ResourceGroupName $vmss.ResourceGroupName -VMScaleSetName $vmss.Name
                    
                    if ($vmssInstances) {
                        Write-LogMessage "      Found $($vmssInstances.Count) instance(s)"
                        
                        # Process each instance within the scale set
                        foreach ($instance in $vmssInstances) {
                            $ipAddresses = Get-VMSSInstanceIPAddresses -VMSSName $vmss.Name -ResourceGroupName $vmss.ResourceGroupName -InstanceId $instance.InstanceId
                            $hostname = Get-VMSSInstanceHostname -VMSSName $vmss.Name -ResourceGroupName $vmss.ResourceGroupName -InstanceId $instance.InstanceId
                            
                            # Tags are inherited from the parent VMSS resource
                            $appOwner = Get-TagValue -Tags $vmss.Tags -TagName "resource-owner"
                            $contactInfo = Get-TagValue -Tags $vmss.Tags -TagName "contact-info"
                            $application = Get-TagValue -Tags $vmss.Tags -TagName "application"
                            
                            $tagsString = if ($vmss.Tags) {
                                ($vmss.Tags.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; '
                            } else {
                                "No tags"
                            }
                            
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
                        }
                    }
                }
                catch {
                    Write-LogMessage "Error retrieving instances for VMSS $($vmss.Name): $($_.Exception.Message)" -Level "WARNING"
                }
            }
        } else {
            Write-LogMessage "  No VM Scale Sets found in subscription $($subscription.Name)"
        }
    }
    catch {
        Write-LogMessage "Error retrieving VM Scale Sets from subscription $($subscription.Name): $($_.Exception.Message)" -Level "WARNING"
    }
    
}

# Calculate summary statistics by VM type
$regularVMs = ($allResults | Where-Object { $_.VMType -eq "Regular VM" }).Count
$vmssInstances = ($allResults | Where-Object { $_.VMType -eq "VMSS Instance" }).Count

Write-LogMessage ""
Write-LogMessage "=== RESULTS SUMMARY ==="
Write-LogMessage "Total subscriptions processed: $($subscriptions.Count)"
Write-LogMessage "Total virtual machines found: $($allResults.Count)"
Write-LogMessage "  Regular VMs: $regularVMs"
Write-LogMessage "  VMSS Instances: $vmssInstances"


# Generate CSV report and encode for email attachment
$blobName = "virtual-machines-$(Get-Date -Format 'yyyy-MM-dd-HHmmss').csv"
$csvContentBase64 = ""

if ($allResults.Count -gt 0) {
    $csvData = $allResults | ConvertTo-Csv -NoTypeInformation
    $csvContent = $csvData -join [Environment]::NewLine
    
    # Base64 encoding allows CSV to be passed as a string parameter to the email runbook
    $csvBytes = [System.Text.Encoding]::UTF8.GetBytes($csvContent)
    $csvContentBase64 = [System.Convert]::ToBase64String($csvBytes)
}

# Package report metadata and data for the email sender
# This JSON structure is passed in the AdditionalMetadata parameter
$currentDate = Get-Date -Format "yyyy-MM-dd"
$jsonOutput = @{
    reportDate = $currentDate
    reportDateTime = (Get-Date -Format "yyyy-MM-dd HH:mm:ss UTC")
    reportType = "Virtual Machines Report"
    totalVMs = $allResults.Count
    regularVMs = $regularVMs
    vmssInstances = $vmssInstances
    virtualMachines = $allResults
}

# Serialize to JSON for passing to the email runbook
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

# Prepare to invoke the email sender runbook
$emailJobs = @()

# Convert recipient parameters to consistent array format
# Handles both string (from variables) and array input
if ($null -eq $Recipients -or $Recipients.Count -eq 0) {
    Write-LogMessage "No Recipients configured, using default: test@testemail.com" -Level "WARNING"
    $recipientsList = @("test@testemail.com")
} elseif ($Recipients -is [string]) {
    $recipientsList = $Recipients -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }
} else {
    $recipientsList = @($Recipients | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

if ($null -eq $CcRecipients -or $CcRecipients.Count -eq 0) {
    $ccRecipientsList = @()
} elseif ($CcRecipients -is [string]) {
    $ccRecipientsList = $CcRecipients -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }
} else {
    $ccRecipientsList = @($CcRecipients | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

$allRecipients = $recipientsList + $ccRecipientsList

# Start the email sender runbook as a separate job
Write-LogMessage "Starting email job to: $($recipientsList -join ', ') with CC: $($ccRecipientsList -join ', ') ($($allResults.Count) VMs)"

try {
    # Build parameters for the Send-UniversalReportEmail runbook
    $emailParams = @{
        Recipients = if ($recipientsList.Count -gt 0) { $recipientsList } else { @() }
        CcRecipients = if ($ccRecipientsList.Count -gt 0) { $ccRecipientsList } else { @() }
        Subject = "Virtual Machines Report - $currentDate - $($allResults.Count) VM(s) Found"
        Body = "Attached is the latest Azure Virtual Machines report.`n`nTotal VMs: $($allResults.Count)`nRegular VMs: $regularVMs`nVMSS Instances: $vmssInstances`n`nFile name: $blobName"
        ReportType = "Virtual Machines Report"
        ResourceType = "Virtual Machines"
        ManagedIdentityId = $ManagedIdentityId
        AttachmentContent = $csvContentBase64
        AttachmentName = $blobName
        AdditionalMetadata = (@{
            reportData = $jsonData
            resourceCount = $allResults.Count
            regularVMs = $regularVMs
            vmssInstances = $vmssInstances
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
        recipients = $allRecipients
        resourceCount = $allResults.Count
    }
}
catch {
    Write-LogMessage "Failed to start email job: $($_.Exception.Message)" -Level "ERROR"
    $emailJobs += @{
        success = $false
        error = $_.Exception.Message
        recipients = $allRecipients
        resourceCount = $allResults.Count
    }
}

# Calculate final statistics for monitoring/logging
$successfulJobs = ($emailJobs | Where-Object { $_.success -eq $true }).Count
$failedJobs = ($emailJobs | Where-Object { $_.success -eq $false }).Count

Write-LogMessage ""
Write-LogMessage "=== EXECUTION SUMMARY ==="
Write-LogMessage "Total VMs found: $($allResults.Count)"
Write-LogMessage "  Regular VMs: $regularVMs"
Write-LogMessage "  VMSS Instances: $vmssInstances"
Write-LogMessage "Email recipients: To: $($recipientsList -join ', '), CC: $($ccRecipientsList -join ', ')"
Write-LogMessage "Email jobs started successfully: $successfulJobs"
Write-LogMessage "Email jobs failed to start: $failedJobs"
Write-LogMessage "Script completed at: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') UTC"

# Write accumulated logs to output streams
Write-Verbose $logOutput.ToString()
Write-Output $logOutput.ToString()

# Return structured result for monitoring and job chaining
return @{
    Success = ($failedJobs -eq 0)
    TotalVMs = $allResults.Count
    RegularVMs = $regularVMs
    VMSSInstances = $vmssInstances
    Recipients = $allRecipients
    EmailJobsStarted = $successfulJobs
    EmailJobsFailed = $failedJobs
    EmailJobs = $emailJobs
}

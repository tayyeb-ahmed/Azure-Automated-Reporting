# Local Testing Scripts for Azure Automated Reporting

This directory contains local testing versions of the PowerShell runbooks that can be run from your local machine to test the scripts before deploying them to Azure Automation.

## Overview

The local testing scripts are modified versions of the production runbooks that:
- Use interactive Azure authentication instead of managed identity
- Provide detailed console output with progress indicators
- Save results to local CSV and JSON files
- Include enhanced error handling and logging
- Allow testing with specific subscriptions or all accessible subscriptions

## Prerequisites

Before running these scripts, ensure you have:

1. **PowerShell 5.1 or PowerShell 7+**
2. **Azure PowerShell Module**:
   ```powershell
   Install-Module -Name Az -AllowClobber -Scope CurrentUser
   ```
3. **Azure CLI** (optional, for some advanced features):
   ```bash
   # Windows
   winget install Microsoft.AzureCLI
   
   # macOS
   brew install azure-cli
   ```
4. **Appropriate Azure permissions**:
   - Reader access to subscriptions you want to test
   - Application.Read.All permission for App Registration scripts
   - Access to Azure Resource Graph

## Scripts Available

### 1. Local-Get-AppRegistrationExpiringSecrets.ps1
**Purpose**: Generates a report of app registrations with secrets expiring within a specified timeframe.

**Key Features**:
- Interactive Azure authentication
- Configurable expiry threshold (default: 60 days)
- Progress indicators for large tenants
- Owner information retrieval
- JSON output for email grouping

**Usage**:
```powershell
# Basic usage - all app registrations with default 60-day threshold
.\Local-Get-AppRegistrationExpiringSecrets.ps1

# Custom expiry threshold and output paths
.\Local-Get-AppRegistrationExpiringSecrets.ps1 -ExpiryThresholdDays 30 -OutputPath ".\custom-report.csv"

# Specific tenant
.\Local-Get-AppRegistrationExpiringSecrets.ps1 -TenantId "your-tenant-id"
```

**Parameters**:
- `ExpiryThresholdDays`: Days before expiry to include (default: 60)
- `OutputPath`: CSV output file path (default: .\app-registration-secrets-report.csv)
- `JsonOutputPath`: JSON output file path (default: .\app-registration-secrets-report.json)
- `ShowProgress`: Show detailed progress (default: true)
- `TenantId`: Specific tenant ID to authenticate against

### 2. Local-Get-KeyVaultAccessPolicies.ps1
**Purpose**: Reports on Key Vaults still using access policies (not RBAC).

**Usage**:
```powershell
# All accessible subscriptions
.\Local-Get-KeyVaultAccessPolicies.ps1

# Specific subscriptions only
.\Local-Get-KeyVaultAccessPolicies.ps1 -SubscriptionIds @("sub-id-1", "sub-id-2")

# Skip email grouping for simple CSV output
.\Local-Get-KeyVaultAccessPolicies.ps1 -SkipEmailGrouping
```

**Parameters**:
- `OutputPath`: CSV output file path
- `JsonOutputPath`: JSON output file path
- `SubscriptionIds`: Array of specific subscription IDs to scan
- `SkipEmailGrouping`: Skip contact grouping for simple output
- `ShowProgress`: Show detailed progress
- `TenantId`: Specific tenant ID

### 3. Local-Get-PostgreSQLServerAdmins.ps1
**Purpose**: Reports on PostgreSQL Flexible Servers and their EntraID administrators.

**Usage**:
```powershell
# All servers with EntraID authentication
.\Local-Get-PostgreSQLServerAdmins.ps1

# Include servers without EntraID authentication
.\Local-Get-PostgreSQLServerAdmins.ps1 -IncludeAllServers

# Specific subscriptions
.\Local-Get-PostgreSQLServerAdmins.ps1 -SubscriptionIds @("sub-id-1", "sub-id-2")
```

**Parameters**:
- `IncludeAllServers`: Include servers using only PostgreSQL authentication
- `SubscriptionIds`: Array of specific subscription IDs to scan
- Other standard parameters (OutputPath, JsonOutputPath, etc.)

### 4. Local-Get-PublicIPAddresses.ps1
**Purpose**: Reports on all public IP addresses across subscriptions.

**Usage**:
```powershell
# All public IPs
.\Local-Get-PublicIPAddresses.ps1

# Specific subscriptions with simple output
.\Local-Get-PublicIPAddresses.ps1 -SubscriptionIds @("sub-id-1") -SkipEmailGrouping
```

### 5. Local-Send-IndividualReportEmails.ps1
**Purpose**: Demonstrates email sending patterns and tests email grouping logic.

**Usage**:
```powershell
# Test email grouping with sample data
$sampleData = Import-Csv ".\some-report.csv"
.\Local-Send-IndividualReportEmails.ps1 -ReportType "Test Report" -ReportData $sampleData

# Override all emails to go to test address
.\Local-Send-IndividualReportEmails.ps1 -ReportType "Test Report" -ReportData $sampleData -TestEmailAddress "test@example.com"
```

**Parameters**:
- `ReportType`: Type of report being sent
- `ReportData`: Array of report data objects
- `TestEmailAddress`: Override all recipient emails for testing
- `TestMode`: Always true for local testing (simulates email sending)

### 6. Local-Test-KeyVaultAccessPolicies.ps1
**Purpose**: Test version that limits scope to specific subscriptions with TEST prefixes.

**Usage**:
```powershell
# Test with specific subscriptions
.\Local-Test-KeyVaultAccessPolicies.ps1 -TestSubscriptionIds @("test-sub-id-1", "test-sub-id-2")
```

### 7. Local-Test-PublicIPAddresses.ps1
**Purpose**: Test version for public IP reporting with limited scope.

**Usage**:
```powershell
# Test with specific subscriptions
.\Local-Test-PublicIPAddresses.ps1 -TestSubscriptionIds @("test-sub-id-1", "test-sub-id-2")
```

## Common Parameters

Most scripts support these common parameters:

- `OutputPath`: Path for CSV output file
- `JsonOutputPath`: Path for JSON output file
- `ShowProgress`: Display detailed progress information (default: true)
- `TenantId`: Specific Azure tenant ID to authenticate against
- `SubscriptionIds`: Array of subscription IDs to limit scope
- `SkipEmailGrouping`: Skip contact-based grouping for simpler output

## Authentication

All scripts use interactive Azure authentication:

1. **First run**: You'll be prompted to sign in via browser
2. **Subsequent runs**: May use cached credentials
3. **Multi-tenant**: Use `-TenantId` parameter for specific tenants

To clear cached credentials:
```powershell
Clear-AzContext -Force
```

## Output Files

Each script generates two types of output:

### CSV Files
- Standard tabular format
- Easy to open in Excel or import into other tools
- Contains all discovered resources with their properties

### JSON Files
- Structured data grouped by contact/owner
- Includes metadata like report date, totals, etc.
- Designed for programmatic processing or email automation

## Testing Workflow

1. **Start Small**: Test with 1-2 subscriptions first
2. **Verify Permissions**: Ensure you have appropriate access
3. **Check Output**: Review CSV and JSON files for expected data
4. **Expand Scope**: Gradually test with more subscriptions
5. **Validate Logic**: Use test versions to verify email grouping

## Example Testing Session

```powershell
# Navigate to local-testing directory
cd local-testing

# Test app registration secrets (small scope first)
.\Local-Get-AppRegistrationExpiringSecrets.ps1 -ExpiryThresholdDays 90

# Review the output
Get-Content .\app-registration-secrets-report.csv | Select-Object -First 10

# Test Key Vault access policies for specific subscriptions
.\Local-Test-KeyVaultAccessPolicies.ps1 -TestSubscriptionIds @("your-test-subscription-id")

# Test email grouping logic
$testData = Import-Csv .\TEST-keyvault-access-policies-report.csv
.\Local-Send-IndividualReportEmails.ps1 -ReportType "Key Vault Test" -ReportData $testData -TestEmailAddress "your-email@company.com"
```

## Troubleshooting

### Common Issues

1. **Authentication Failures**:
   ```powershell
   # Clear cached credentials and try again
   Clear-AzContext -Force
   Connect-AzAccount
   ```

2. **Permission Errors**:
   - Ensure you have Reader access to subscriptions
   - For App Registration scripts, you need Application.Read.All permission
   - Contact your Azure administrator if needed

3. **Resource Graph Errors**:
   - Some queries may timeout with large result sets
   - Try limiting scope with `-SubscriptionIds` parameter

4. **Empty Results**:
   - Verify you have access to the expected subscriptions
   - Check that resources exist in the subscriptions you're testing
   - Review the console output for any error messages

### Getting Help

1. **Verbose Output**: Most scripts provide detailed console output
2. **Error Messages**: Pay attention to specific error messages and status codes
3. **Test Mode**: Use the test versions of scripts to limit scope
4. **Incremental Testing**: Start with small scopes and expand gradually

## Differences from Production Scripts

| Feature | Production Scripts | Local Testing Scripts |
|---------|-------------------|----------------------|
| Authentication | Managed Identity | Interactive Login |
| Output | Automation Account logs | Console + Local files |
| Scope | All accessible subscriptions | Configurable scope |
| Error Handling | Automation-focused | User-friendly console output |
| Progress | Minimal logging | Detailed progress indicators |

## Security Considerations

- **Credentials**: Scripts use interactive authentication - no stored credentials
- **Output Files**: CSV/JSON files may contain sensitive information - handle appropriately
- **Scope**: Always test with limited scope before running against all subscriptions
- **Permissions**: Follow principle of least privilege - only grant necessary access

## Next Steps

After successful local testing:

1. **Deploy to Automation Account**: Use the production versions in the `runbooks` directory
2. **Configure Schedules**: Set up appropriate scheduling for regular reports
4. **Monitor Execution**: Review Automation Account job logs regularly

## Support

For issues or questions:
- Review the console output for specific error messages
- Check Azure permissions and access
- Verify subscription IDs and resource existence
- Contact the Cloud Operations team for assistance

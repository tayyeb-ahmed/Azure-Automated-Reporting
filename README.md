# Azure Automated Reporting Infrastructure

This repository contains the infrastructure as code (IaC) for the Azure Automated Reporting system. The infrastructure is defined using Terraform modules and deployed using Terragrunt as a wrapper for environment-specific configurations.

## Overview

The Azure Automated Reporting system automatically generates and distributes reports about Azure resources. The system uses Azure Automation Account runbooks for both report generation and email distribution:

1. **PowerShell Runbooks** in Azure Automation Account query Azure resources (via Azure APIs, Resource Graph, or Microsoft Graph)
2. The runbooks process the data and group it by owner/contact
3. The runbooks call a **Universal Email Sender Runbook** (`Send-UniversalReportEmail.ps1`) to send personalized emails to each owner
4. Each owner receives only their relevant data in a formatted HTML email with optional CSV attachments

### Current Reports

| Report Type | Description | Email Distribution |
|-------------|-------------|-------------------|
| Public IP | Lists all public IP addresses across subscriptions with details like allocation method and application tags | Emails to specified recipients |
| Key Vault Access Policies | Lists Key Vaults using access policies with application tags and access policy details | Individual emails to contact-info tag owners |
| PostgreSQL Flexible Servers Admins | Lists PostgreSQL Flexible Servers with their EntraID administrators across all subscriptions | Individual emails to server administrators |
| App Registration Secrets | Lists app registrations with expiring or expired secrets | Individual emails to app registration owners |
| Virtual Machines | Lists all virtual machines across subscriptions including regular VMs, VM Scale Set instances, and Azure Arc machines | Emails to specified recipients |

The infrastructure is deployed via a Jenkins pipeline and uses Terragrunt to manage environment-specific configurations.

## Repository Structure

```
azure-automated-reporting/
├── _common/                      # Common Terragrunt configurations
│   ├── automation-account.hcl    # Common config for automation account
│   ├── base.hcl                  # Common config for base resources
│   └── storage.hcl               # Common config for storage resources
├── impl/                         # Implementation for different environments
│   ├── prd/                      # Production environment
│   │   ├── env.hcl               # Environment-specific variables
│   │   └── azure/
│   │       └── east-us/          # Azure East US region
│   │           ├── automation-account/
│   │           │   └── terragrunt.hcl
│   │           ├── base/
│   │           │   └── terragrunt.hcl
│   │           └── storage/
│   │               └── terragrunt.hcl
│   └── sbx/                      # Sandbox environment
│       ├── env.hcl               # Environment-specific variables
│       └── azure/
│           └── east-us/          # Similar structure as production
├── modules/                      # Terraform modules
│   └── azure/
│       ├── automation-account/   # Automation account module
│       ├── base/                 # Base resources module
│       └── storage/              # Storage module
├── runbooks/                     # PowerShell runbook scripts
│   ├── Send-UniversalReportEmail.ps1          # Universal email sender (called by all reports)
│   ├── Get-PublicIPAddresses.ps1              # Public IP address report
│   ├── Get-KeyVaultAccessPolicies.ps1         # Key Vault access policies report
│   ├── Get-PostgreSQLServerAdmins.ps1         # PostgreSQL admins report
│   ├── Get-AppRegistrationExpiringSecrets.ps1 # App registration secrets report
│   └── Get-AllVirtualMachines.ps1             # Virtual machines report
└── terragrunt.hcl                # Root Terragrunt configuration
```

## Architecture and Components

The solution follows a modular architecture with the following components:

1. **Base Module**: Creates the resource group
2. **Storage Module**: Creates the storage account and containers (currently unused due to network restrictions)
3. **Automation Account Module**: Creates Azure Automation Account with:
   - User-assigned managed identity
   - PowerShell runbooks (uploaded from `runbooks/` directory)
   - Automation variables for configuration
   - Schedules for automated execution

### Report Generation Flow

1. **Report Generation Runbooks** (e.g., `Get-PublicIPAddresses.ps1`):
   - Scheduled to run monthly via Azure Automation schedules (or can be triggered manually)
   - Query Azure resources using Azure APIs, Resource Graph, or Microsoft Graph
   - Process and group data by owner/contact
   - Generate CSV reports for email attachments
   - Call the **Send-UniversalReportEmail** runbook for email distribution

2. **Universal Email Sender Runbook** (`Send-UniversalReportEmail.ps1`):
   - Receives structured data from report generation runbooks
   - Formats data into HTML email with tables and styling
   - Supports CSV attachments embedded in emails
   - Sends emails via Microsoft Graph API using managed identity
   - Supports multiple recipients with CC functionality
   - Returns success/failure status to the calling runbook

### Managed Identities

The solution uses a User-Assigned Managed Identity for authentication and authorization:

- **automation-account-identity**: Used by all runbooks in the Automation Account
  - Reader role on management groups for querying resources
  - Mail.Send permission in Microsoft Graph for sending emails

## Testing Runbooks Locally

The `local-testing` directory contains scripts for testing runbooks locally before deploying to Azure Automation:

- Test scripts connect to Azure using your local credentials
- They mimic the Automation Account environment by reading similar variables
- See [local-testing/README.md](local-testing/README.md) for detailed instructions



## Creating a New Report

All reports follow a standardized pattern using PowerShell runbooks and the Universal Email Sender Runbook. See [RUNBOOK_GUIDE.md](RUNBOOK_GUIDE.md) for detailed instructions.

### Quick Start Steps

#### 1. Create PowerShell Runbook Script

Create a script in the `runbooks` directory following this pattern:
- Connect to Azure using the managed identity
- Query the required Azure resources
- Process and format the data
- Generate CSV reports for email attachments
- Call the `Send-UniversalReportEmail` runbook with appropriate parameters

Use existing runbooks like `Get-PublicIPAddresses.ps1` as a reference, or use the boilerplate template `runbooks/Template-NewReport.ps1`.

#### 2. Register the Runbook

Add the runbook to the Automation Account configuration:

```hcl
# In impl/sbx/azure/east-us/automation-account/terragrunt.hcl
inputs = {
  # Global automation variables (shared by all runbooks)
  storage_account_name       = local.storage_account_name
  automation_subscription_id = local.subscription_id
  automation_account_name    = local.automation_account_name

  runbooks = [
    {
      name         = "Get-YourNewReport"
      description  = "Generates report of your resources"
      log_verbose  = true
      log_progress = true
      content_file = "${local.ps_runbooks_dir}/Get-YourNewReport.ps1"
      parameters = {
        # Only include RUNBOOK-SPECIFIC parameters here
        # Common parameters (ManagedIdentityId, StorageAccountName, etc.) are global
        Recipients   = "user1@example.com,user2@example.com"  # Comma-separated list
        CcRecipients = "cc1@example.com,cc2@example.com"      # Optional CC recipients
      }
    }
  ]
}
```

**Parameter Handling**: The system uses a two-tier approach for automation variables:
- **Global Variables**: Common parameters like `ManagedIdentityId`, `StorageAccountName`, `AutomationAccountName`, `ResourceGroupName`, and `AutomationSubscriptionId` are created once and shared by all runbooks
- **Runbook-Specific Variables**: Parameters defined in the `parameters` block are created as `{RunbookName}_{ParameterName}` (e.g., `Get-PublicIPAddresses_Recipients`)

**Example - Recipients Configuration**:
- `Recipients`: Comma-separated list of primary recipients (runbook-specific)
- `CcRecipients`: Comma-separated list of CC recipients (runbook-specific, optional)
- These are stored as automation variables like `Get-PublicIPAddresses_Recipients` and read dynamically by the runbook

#### 4. Configure Scheduling (Optional)

Configure Azure Automation schedules to run the runbook periodically.

Add a `schedule` block to your runbook configuration to enable automated execution:

```hcl
  # Schedule: Run monthly on the 1st at 9:00 AM Eastern Time
  schedule = {
    frequency   = "Month"        # OneTime, Day, Hour, Week, Month
    interval    = 1              # Every 1 month
    start_time  = "2025-11-01T13:00:00Z"  # ISO 8601 format (UTC)
    timezone    = "America/New_York"      # Timezone for scheduling
    month_days  = [1]            # Run on the 1st of each month
    description = "Monthly report on the 1st at 9:00 AM ET"
  }
```

#### 5. Deploy and Test

Deploy the changes using the Jenkins pipeline and test the report generation.


## Security and Operational Considerations

### Security Features

- All storage accounts have public network access disabled
- All communications use HTTPS and minimum TLS 1.2
- Managed identities are used for authentication
- RBAC is used for authorization with least privilege principle
- Infrastructure encryption is enabled for storage accounts

### Monitoring and Maintenance

- Storage account metrics and logs are available in Azure Monitor
- Regular reviews of RBAC assignments should be performed
- Regular testing of the reporting functionality should be performed

## Troubleshooting

### Common Issues

- **Runbook execution failures**: Check the runbook job history in the Azure Automation Account
- **Email delivery issues**: 
  - Verify managed identity has Mail.Send permission in Microsoft Graph
  - Check runbook job output for detailed error messages
  - Verify sender email address is valid
- **Authentication errors**: Verify managed identity permissions on required resources
- **Module import errors**: Ensure required Az modules are imported in the Automation Account

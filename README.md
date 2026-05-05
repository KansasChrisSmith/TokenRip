# TokenRip – Azure Logic App for Session Revocation

## Overview

**TokenRip** is an Azure Logic App that automatically revokes all active sessions for users within a specified Azure AD group on a scheduled basis. This solution is designed for security teams and administrators who need to enforce session termination policies across multiple users simultaneously—such as during security incidents, offboarding processes, or compliance requirements.

When triggered, TokenRip:
1. Retrieves all users in a target Azure AD group (including transitive members)
2. Initiates sign-in session revocation for each user via the Microsoft Graph API
3. Processes users in efficient batches to handle large groups quickly
4. Runs on a customizable schedule (daily, hourly, weekly, or monthly)

---

## What It Does

### Core Functionality

- **User Discovery**: Queries Azure AD to find all members of a specified group using the Microsoft Graph `/transitiveMembers` endpoint, which includes nested group members
- **Session Revocation**: Calls the `/revokeSignInSessions` endpoint for each user, forcing them to re-authenticate on all devices and applications
- **Batch Processing**: Groups revocation requests into batches of up to 20 users to maximize efficiency and stay within API limits
- **Scheduled Execution**: Runs on a configurable schedule (default: daily) without manual intervention
- **Managed Identity Security**: Uses Azure's System-Assigned Managed Identity to authenticate with Microsoft Graph, eliminating the need to store credentials

### Use Cases

- **Security Incident Response**: Instantly revoke sessions for compromised user accounts
- **Offboarding Automation**: Terminate access for departing employees across all sessions
- **Compliance Requirements**: Enforce periodic session resets for sensitive groups
- **Access Control**: Revoke sessions for users when they're removed from or added to specific security groups
- **Multi-Tenant Management**: Centralized session revocation across your organization

---

## Prerequisites

Before deploying TokenRip, ensure you have:

1. **Azure Subscription**: An active Azure subscription where you can create Logic Apps
2. **Azure CLI or Cloud Shell**: For running the permission setup script
3. **Permissions**: 
   - Azure: Ability to create Logic Apps and assign roles in your subscription
   - Microsoft Graph: Directory Administrator or Application Administrator role in Azure AD
4. **Target Group**: An Azure AD security group containing the users whose sessions should be revoked

---

## Deployment

### Step 1: Deploy the Logic App

The Logic App is defined in **`riptoken.json`**, an Azure Resource Manager (ARM) template.

**Option A: Using Azure Portal**

1. Go to the [Azure Portal](https://portal.azure.com)
2. Search for "Deploy a custom template"
3. Select "Build your own template in the editor"
4. Paste the contents of `riptoken.json`
5. Click **Save** and fill in the required parameters:
   - **Subscription**: Choose your subscription
   - **Resource Group**: Select or create a resource group
   - **Logic App Name**: Give your Logic App a unique name (e.g., `TokenRip-SessionRevoke`)
   - **Group ID**: Enter the ObjectID of your target Azure AD group (see below for finding this)
   - **Recurrence Frequency**: Choose `Day`, `Hour`, `Week`, or `Month` (default: `Day`)
   - **Recurrence Interval**: How many of the selected frequency units between runs (default: `1`)
6. Review and click **Create**

**Option B: Using Azure CLI**

```bash
# Set your variables
RESOURCE_GROUP="myResourceGroup"
LOCATION="eastus"
LOGIC_APP_NAME="TokenRip-SessionRevoke"
GROUP_ID="12345678-1234-1234-1234-123456789012"

# Deploy the template
az deployment group create \
  --resource-group $RESOURCE_GROUP \
  --template-file riptoken.json \
  --parameters logicAppName=$LOGIC_APP_NAME groupId=$GROUP_ID
```

### Step 2: Grant Microsoft Graph Permissions

After deployment, your Logic App's managed identity needs permissions to revoke sessions. Run the **`GraphPerms.ps1`** PowerShell script:

```powershell
# Run the script
.\GraphPerms.ps1

# When prompted, enter your Logic App name (e.g., "TokenRip-SessionRevoke")
# The script will guide you through Azure authentication
```

**What the script does:**
- Locates your Logic App across all accessible subscriptions
- Retrieves its Managed Identity principal ID
- Assigns the following Microsoft Graph application roles:
  - **User.RevokeSessions.All**: Required to revoke user sign-in sessions
  - **Directory.Read.All**: Required to read group membership and user details
- Validates the assignments were successful

> **Note**: You must have Global Administrator or Application Administrator privileges in Azure AD to run this script.

### Step 3: Verify Deployment

1. Go to the [Azure Portal](https://portal.azure.com)
2. Navigate to your Resource Group
3. Open the Logic App named `TokenRip-SessionRevoke`
4. Confirm the **Status** is **Enabled**
5. Under **Recurrence** trigger, verify your schedule settings are correct

---

## Finding Your Group ID

You need the Azure AD Group **ObjectID** (not the display name). Here are three ways to find it:

**Method 1: Azure Portal**
1. Go to **Azure AD** → **Groups** → **All Groups**
2. Search for your group by name
3. Open the group and copy the **Object ID** from the Overview page

**Method 2: Azure CLI**
```bash
az ad group show --group "Group Display Name" --query id -o tsv
```

**Method 3: PowerShell (Microsoft Graph)**
```powershell
Get-MgGroup -Filter "displayName eq 'Group Display Name'" | Select-Object Id
```

---

## Configuration

### Adjusting the Recurrence Schedule

After deployment, you can modify when the Logic App runs:

1. Open the Logic App in the Azure Portal
2. Click **Edit** (or go to **Logic App Designer**)
3. Expand the **Recurrence** trigger
4. Adjust:
   - **Frequency**: Minute, Hour, Day, Week, or Month
   - **Interval**: How many units of the frequency between runs
5. Click **Save**

**Examples:**
- Run daily at 2 AM: Frequency = `Day`, Interval = `1`
- Run every 6 hours: Frequency = `Hour`, Interval = `6`
- Run weekly on Mondays: Frequency = `Week`, Interval = `1`, plus schedule settings
- Run monthly: Frequency = `Month`, Interval = `1`

### Changing the Target Group

To revoke sessions for a different group:

1. Open the Logic App in the Azure Portal
2. Click **Edit**
3. Expand the **Initialize_NextLink** action
4. Update the **groupId** parameter in the URL with your new group's Object ID
5. Click **Save**

Alternatively, re-deploy the template with a different `groupId` parameter.

---

## How It Works: Technical Details

### Workflow Overview

1. **Trigger**: Recurrence trigger fires on schedule
2. **Initialize Variables**: Sets up a `nextLink` variable for pagination and `batch`/`counter` for batch processing
3. **Loop Through Pages**: Iterates through all users in the group (handles pagination automatically)
4. **Process Each User**: For every user found:
   - Increments a counter
   - Adds a revocation request to the batch
   - When batch reaches 20 requests, sends them to Microsoft Graph
   - Resets the batch for the next set of users
5. **Final Batch**: After the loop completes, any remaining users (less than 20) are sent in a final batch
6. **Pagination**: Automatically handles groups with more than 999 members using the `@odata.nextLink` response

### Key Features

- **Transitive Member Resolution**: Uses `/transitiveMembers` to include nested group members
- **Batch API Efficiency**: Microsoft Graph `$batch` API processes up to 20 requests per call, minimizing API calls
- **Pagination Support**: Handles groups of any size using the OData `@odata.nextLink`
- **Idempotent**: Running the Logic App multiple times is safe—users already logged out remain unaffected
- **Managed Identity**: No credentials stored; uses Azure's secure managed identity authentication

---

## Monitoring and Logging

### View Execution History

1. Open the Logic App in the Azure Portal
2. Click **Runs history** in the Overview
3. Click any run to see its details and status

### Monitor Specific Actions

In the Logic App run details, you can expand each action to see:
- **Input**: Data sent to the action
- **Output**: Data returned by the action
- **Status**: Success, Failed, or Skipped

### Common Issues

| Issue | Solution |
|-------|----------|
| Logic App runs but shows `Unauthorized` errors | Re-run `GraphPerms.ps1` to ensure permissions are assigned |
| Logic App never runs | Check the recurrence trigger settings in the Logic App Designer |
| Some users aren't revoked | Verify the group ID is correct and users are actually members of the group |
| Batch operations fail | The group may have more than 20,000 members—contact Microsoft Support for guidance |

---

## Security Considerations

1. **Least Privilege**: The Logic App only has permissions to:
   - Read group and user information from Azure AD
   - Revoke user sessions (no other permissions)
   
2. **Managed Identity**: No secrets or credentials are stored; authentication uses Azure's managed identity

3. **Audit Trail**: All session revocations are logged in Azure AD Sign-in Logs and can be reviewed in the portal:
   - Go to **Azure AD** → **Sign-in logs**
   - Filter by **Conditional Access** status or **Sign-out event**

4. **Impact**: Revoking sessions forces users to re-authenticate. Plan for minimal disruption during business off-hours

---

## Troubleshooting

### Permission Errors

If you see `Unauthorized` in the Logic App run details:
```powershell
# Re-run the permissions script
.\GraphPerms.ps1
```

Then wait 10-15 minutes for Azure to propagate the permissions and rerun the Logic App.

### Group Not Found

Verify the group ID:
```bash
az ad group show --group "Your Group Name" --query id -o tsv
```

If the group doesn't exist, create it first in Azure AD.

### Large Group Performance

For groups with thousands of users, the Logic App may take several minutes. The workflow is optimized to handle large groups, but consider:
- Running during off-peak hours
- Increasing the `timeout` in the ARM template (currently `PT6H` = 6 hours)

### Manual Trigger

To test the Logic App immediately without waiting for the schedule:

1. Open the Logic App in the Azure Portal
2. Click **Run trigger** → **Recurrence**
3. Click **Run**

---

## Files in This Repository

- **`riptoken.json`**: ARM template for the Logic App. Use this to deploy the solution.
- **`GraphPerms.ps1`**: PowerShell script to assign required Microsoft Graph permissions to the Logic App's managed identity.
- **`Azure Logic App Session Revocation Deployment Guide.pdf`**: Detailed deployment and configuration guide (PDF).
- **`README.md`**: This file.

---

## Support and Contributions

This is a sample solution provided for security and compliance automation. For issues or improvements:

1. **Report Issues**: Open an issue on GitHub with details about your error
2. **Contribute**: Submit pull requests with improvements or fixes
3. **Azure Support**: For Azure-specific issues, contact Microsoft Support

---

## Disclaimer

THIS SAMPLE CODE IS PROVIDED FOR THE PURPOSE OF ILLUSTRATION ONLY AND IS NOT INTENDED TO BE USED IN A PRODUCTION ENVIRONMENT WITHOUT THOROUGH TESTING. THIS SAMPLE CODE AND ANY RELATED INFORMATION ARE PROVIDED "AS IS" WITHOUT WARRANTY OF ANY KIND, EITHER EXPRESS OR IMPLIED.

**Before deploying to production:**
- Test in a development environment
- Plan for user impact (sessions will be terminated)
- Ensure backup authentication methods exist
- Review Azure AD audit logs for compliance

---

## License

This project is provided as-is for use by the Azure community.

---

**Last Updated**: May 5, 2026  
**Version**: 1.0

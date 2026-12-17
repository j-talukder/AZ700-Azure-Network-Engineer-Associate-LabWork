<#
.SYNOPSIS
    Deploys the spoke environment into Tenant A.

.NOTES
    PowerShell scripts deployment order:
        1 - Documentation - OnPremises-Script.ps1  (Tenant A)
        2 - Documentation - VWAN-Script.ps1        (Tenant B)
        3 - Documentation - Spoke.ps1              (Tenant A)
#>

# ===================== Log into Azure subscription =====================

$GUIDPattern = '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$'

do
{
    $TenantID = (Read-Host "Enter Tenant ID").Trim()
    if ($TenantID -notmatch $GUIDPattern)
    {
        Write-Host "Invalid Tenant ID format, try again." -ForegroundColor Red
    }
}
until ($TenantID -match $GUIDPattern)

do
{
    $SubscriptionID = (Read-Host "Enter Subscription ID").Trim()
    if ($SubscriptionID -notmatch $GUIDPattern)
    {
        Write-Host "Invalid Subscription ID format, try again." -ForegroundColor Red
    }
}
until ($SubscriptionID -match $GUIDPattern)

$AdminPassword = Read-Host "Enter VM admin password"

az login --tenant $TenantID
az account set --subscription $SubscriptionID

# ===================== Variables =====================

$ResourceGroupSpoke = "Spoke01"
$Location="UK South"

# ===================== Resource group =====================

az group create `
    --name $ResourceGroupSpoke `
    --location $Location

# ===================== VNet and subnets =====================

az network vnet create `
    --resource-group $ResourceGroupSpoke `
    --location $Location `
    --name "Vnet-Spoke01" `
    --address-prefixes "10.4.0.0/16" `
    --subnet-name "WEB-Subnet" `
    --subnet-prefixes "10.4.1.0/24"

# ===================== Virtual machines =====================

az vm create `
--resource-group $ResourceGroupSpoke `
--name WEB02 `
--location $Location `
--vnet-name Vnet-Spoke01 `
--subnet WEB-Subnet `
--image "Ubuntu2204" `
--size Standard_B1ms `
--private-ip-address 10.4.1.4 `
--public-ip-address WEB02-PIP `
--admin-username azureadmin `
--admin-password $AdminPassword

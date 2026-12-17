<#
.SYNOPSIS
    Deploys a P2S VPN gateway lab (AzureLab resource group).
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

$ResourceGroup      = "AzureLab"
$Location           = "UK South"
$VnetName           = "Vnet-Lab"
$VnetAddressPrefix  = "10.60.0.0/16"
$GWSubnetPrefix     = "10.60.255.0/27"
$GWName             = "VPNGW-P2S"
$GWPIPName          = "PIP-VPNGW-P2S"

# ===================== Resource group =====================

az group create `
    --name $ResourceGroup `
    --location $Location

# ===================== VNet and subnets =====================

az network vnet create `
    --resource-group $ResourceGroup `
    --location $Location `
    --name $VnetName `
    --address-prefixes $VnetAddressPrefix `
    --subnet-name GatewaySubnet `
    --subnet-prefixes $GWSubnetPrefix

az network vnet subnet create `
    --resource-group $ResourceGroup `
    --vnet-name $VnetName `
    --name Shared-Services `
    --address-prefixes 10.60.2.0/24

az network vnet subnet create `
    --resource-group $ResourceGroup `
    --vnet-name $VnetName `
    --name Workload-Subnet `
    --address-prefixes 10.60.1.0/24

# ===================== Gateway public IP =====================

az network public-ip create `
    --resource-group $ResourceGroup `
    --location $Location `
    --name $GWPIPName `
    --allocation-method Static `
    --sku Standard `
    --zone 1 2 3

# ===================== Virtual machines =====================

az vm create `
    --resource-group $ResourceGroup `
    --name DC01 `
    --location $Location `
    --vnet-name $VnetName `
    --subnet Shared-Services `
    --image "MicrosoftWindowsServer:WindowsServer:2022-datacenter-g2:latest" `
    --size Standard_B2ms `
    --private-ip-address 10.60.2.4 `
    --public-ip-address DC01-PIP `
    --admin-username azureadmin `
    --admin-password $AdminPassword `
    --no-wait

az vm create `
    --resource-group $ResourceGroup `
    --name NPS01 `
    --location $Location `
    --vnet-name $VnetName `
    --subnet Shared-Services `
    --image "MicrosoftWindowsServer:WindowsServer:2022-datacenter-g2:latest" `
    --size Standard_B2ms `
    --private-ip-address 10.60.2.5 `
    --public-ip-address NPS01-PIP `
    --admin-username azureadmin `
    --admin-password $AdminPassword `
    --no-wait

az vm create `
    --resource-group $ResourceGroup `
    --name Web01 `
    --location $Location `
    --vnet-name $VnetName `
    --subnet Workload-Subnet `
    --image "Ubuntu2204" `
    --size Standard_B4ms `
    --private-ip-address 10.60.1.4 `
    --public-ip-address WEB01-PIP `
    --admin-username azureadmin `
    --admin-password $AdminPassword `
    --no-wait

# ===================== VPN gateway =====================

# 30 minutes+ deployment
az network vnet-gateway create `
    --resource-group $ResourceGroup `
    --location $Location `
    --name $GWName `
    --vnet $VnetName `
    --gateway-type Vpn `
    --vpn-type RouteBased `
    --sku VpnGw1AZ `
    --vpn-gateway-generation Generation1 `
    --public-ip-addresses $GWPIPName

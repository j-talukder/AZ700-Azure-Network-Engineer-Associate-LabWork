<#
.SYNOPSIS
    Deploys the simulated on-premises environment into Tenant A.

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
az account set --subscription $SubscriptionId

# ===================== Variables =====================

$ResourceGroupOnPrem="OnPremises"
$Location="UK South"

# ===================== Resource group =====================

az group create `
--name $ResourceGroupOnPrem `
--location $Location

# ===================== VNet and subnets =====================

az network vnet create `
    --resource-group $ResourceGroupOnPrem `
    --location $Location `
    --name "Vnet-OnPrem" `
    --address-prefixes "192.168.0.0/16" `
    --subnet-name "SharedServices" `
    --subnet-prefixes "192.168.1.0/24"

az network vnet subnet create `
    --resource-group $ResourceGroupOnPrem `
    --vnet-name "Vnet-OnPrem" `
    --name "WEB-Subnet" `
    --address-prefixes "192.168.2.0/24"

# ===================== Virtual machines =====================

az vm create `
--resource-group $ResourceGroupOnPrem `
--name DC01 `
--location $Location `
--vnet-name Vnet-OnPrem `
--subnet SharedServices `
--image  "MicrosoftWindowsServer:WindowsServer:2022-datacenter-g2:latest" `
--size Standard_B2ms `
--private-ip-address 192.168.1.4 `
--public-ip-address DC01-PIP `
--admin-username azureadmin `
--admin-password $AdminPassword `
--no-wait

az vm create `
--resource-group $ResourceGroupOnPrem `
--name NPS01 `
--location $Location `
--vnet-name Vnet-OnPrem `
--subnet SharedServices `
--image  "MicrosoftWindowsServer:WindowsServer:2022-datacenter-g2:latest" `
--size Standard_B2ms `
--private-ip-address 192.168.1.5 `
--public-ip-address NPS01-PIP `
--admin-username azureadmin `
--admin-password $AdminPassword `
--no-wait

az vm create `
--resource-group $ResourceGroupOnPrem `
--name WEB01 `
--location $Location `
--vnet-name Vnet-OnPrem `
--subnet WEB-Subnet `
--image "Ubuntu2204" `
--size Standard_B1ms `
--private-ip-address 192.168.2.4 `
--public-ip-address WEB01-PIP `
--admin-username azureadmin `
--admin-password $AdminPassword `
--no-wait

az vm create `
--resource-group $ResourceGroupOnPrem `
--name VPN01 `
--location $Location `
--vnet-name Vnet-OnPrem `
--subnet SharedServices `
--image "MicrosoftWindowsServer:WindowsServer:2025-datacenter-g2:latest" `
--size Standard_B4ms `
--private-ip-address 192.168.1.6 `
--public-ip-address VPN01-PIP `
--admin-username azureadmin `
--admin-password $AdminPassword

# Enable IP forwarding on VPN01's NIC so it can route traffic
$VPN01NicId = az vm show --resource-group $ResourceGroupOnPrem --name VPN01 --query "networkProfile.networkInterfaces[0].id" -o tsv

az network nic update --ids $VPN01NicId --ip-forwarding true

# ===================== User Defined Routing =====================

az network route-table create `
    --resource-group $ResourceGroupOnPrem `
    --name rt-onprem-to-vwan `
    --location $Location

az network route-table route create `
    --resource-group $ResourceGroupOnPrem `
    --name To-VWAN-P2S `
    --route-table-name rt-onprem-to-vwan `
    --address-prefix 172.16.1.0/24 `
    --next-hop-type VirtualAppliance `
    --next-hop-ip-address 192.168.1.6

az network vnet subnet update `
    --resource-group $ResourceGroupOnPrem `
    --vnet-name "Vnet-OnPrem" `
    --name "SharedServices" `
    --route-table "rt-onprem-to-vwan"

az network vnet subnet update `
    --resource-group $ResourceGroupOnPrem `
    --vnet-name "Vnet-OnPrem" `
    --name "WEB-Subnet" `
    --route-table "rt-onprem-to-vwan"


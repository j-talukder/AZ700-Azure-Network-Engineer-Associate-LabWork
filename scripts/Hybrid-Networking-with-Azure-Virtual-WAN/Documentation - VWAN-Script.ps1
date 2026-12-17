<#
.SYNOPSIS
    Deploys the Virtual WAN environment into Tenant B.

.NOTES
    PowerShell scripts deployment order:
        1 - Documentation - OnPremises-Script.ps1  (Tenant A)
        2 - Documentation - VWAN-Script.ps1        (Tenant B)
        3 - Documentation - Spoke.ps1              (Tenant A)

    Prerequisite: Documentation - OnPremises-Script.ps1 must be completed before running this script.

	Connecting the cross-tenant virtual network "Vnet-Spoke01" to the hub is not
    part of this script. For those steps, see the main write-up:
    Hybrid-Networking-with-Azure-Virtual-WAN.md
#>

# ===================== Prerequisite check =====================

$Confirm = Read-Host "Has Documentation - OnPremises-Script.ps1 completed? (Y/N)"
if ($Confirm -notmatch '^[Yy]$')
{
    Write-Host "Run Documentation - OnPremises-Script.ps1 first, then run this script again." -ForegroundColor Red
    pause
    exit
}

$VPN01PublicIP = Read-Host "Enter VPN01 public IP address"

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

az login --tenant $TenantID
az account set --subscription $SubscriptionID

# ===================== Variables =====================

$ResourceGroupVWAN="AzureLab"
$Location="UK South"
$VirtualWANName="VWAN"
$VirtualHubName="VWAN-Hub01"

# ===================== Resource group =====================

az group create `
    --name $ResourceGroupVWAN `
    --location $Location

# ===================== Virtual WAN and hub =====================

az network vwan create `
    --name $VirtualWANName `
    --resource-group $ResourceGroupVWAN `
    --location $Location `
    --type Standard `
    --branch-to-branch-traffic true

# 30 minutes deployment
az network vhub create `
    --name $VirtualHubName `
    --resource-group $ResourceGroupVWAN `
    --vwan $VirtualWANName `
    --address-prefix "10.3.0.0/16" `
    --location $Location `
    --sku "Standard" `
    --hub-routing-preference "VpnGateway" `
    --no-wait

# ===================== VPN server configurations =====================

az network vpn-server-config create `
    --resource-group $ResourceGroupVWAN `
    --name "RADIUS-IKEv2-Config" `
    --protocols "IkeV2" `
    --auth-types "Radius" `
    --radius-servers address="placeholder" secret="placeholder" score=1 `
    --radius-servers address="192.168.1.5" secret="azurelab" score=1

# Ensure certificate has been created in the path below
az network vpn-server-config create `
    --resource-group $ResourceGroupVWAN `
    --name "CBA-OVPN-Config" `
    --protocols "OpenVPN" `
    --auth-types "Certificate" `
    --vpn-client-root-certs "$env:USERPROFILE\Downloads\P2SRootCert.cer"

az network vpn-server-config create `
    --resource-group $ResourceGroupVWAN `
    --name "RADIUS-OVPN-Config" `
    --protocols "OpenVPN" `
    --auth-types "Radius" `
    --radius-servers address="placeholder" secret="placeholder" score=1 `
    --radius-servers address="192.168.1.5" secret="azurelab" score=1

# ===================== VPN gateways =====================

# 30 minutes+ deployment
az network vpn-gateway create `
    --resource-group $ResourceGroupVWAN `
    --location "UK South" `
    --vhub $VirtualHubName `
    --name "VPN-S2S-Gateway" `
    --scale-unit 1 `
    --no-wait

$ConfigId = az network vpn-server-config show `
    --resource-group $ResourceGroupVWAN `
    --name "CBA-OVPN-Config" `
    --query "id" `
    --output tsv

# 30 minutes+ deployment
az network p2s-vpn-gateway create `
    --resource-group $ResourceGroupVWAN `
    --vhub $VirtualHubName `
    --name "VPN-P2S-Gateway" `
    --scale-unit 1 `
    --vpn-server-config $ConfigId `
    --address-space "172.16.1.0/24" `
    --no-wait

# ===================== S2S site and connection =====================

az network vpn-site create `
    --name "OnPremises" `
    --resource-group $ResourceGroupVWAN `
    --location $Location `
    --ip-address $VPN01PublicIP `
    --address-prefixes "192.168.0.0/16" `
    --virtual-wan $VirtualWANName `
    --device-vendor "Azure" `
    --device-model "Simulated" `
    --link-speed 100

az network vpn-gateway connection create `
    --name "OnPremises-Connection" `
    --resource-group $ResourceGroupVWAN `
    --gateway-name "VPN-S2S-Gateway" `
    --remote-vpn-site "OnPremises"

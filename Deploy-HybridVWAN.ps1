<#
.SYNOPSIS
    Deploys the Azure resources for the lab "Azure Virtual WAN: Hybrid Hub-and-Spoke with S2S and P2S VPN".

.DESCRIPTION
    Azure CLI commands, run from PowerShell, in this order:
      1. Resource groups
      2. Virtual WAN, virtual hub and S2S gateway
      3. User VPN configurations and P2S gateway
      4. Simulated on-premises network, VMs and user-defined routes
      5. Spoke network and WEB02 (remote tenant)
      6. VPN site and S2S connection

    Configuration inside the VMs (AD DS, NPS, RRAS, nginx) is done manually, as described in the document.

.NOTES
    - Sign in first with: az login
    - The VM admin password is prompted for, so it is not stored in this file.
    - The RADIUS shared secret is the lab value "azurelab". Use a long, random secret outside a lab.
    - The spoke (section 5) belongs in the remote tenant: sign in to that tenant before running it.
#>

# ---------------------------------------------------------------------------
# Variables
# ---------------------------------------------------------------------------
$Location            = "UK South"

$ResourceGroupVWAN   = "AzureLab"
$ResourceGroupOnPrem = "OnPremises"
$ResourceGroupSpoke  = "Spoke01"

$VirtualWANName      = "VWAN"
$VirtualHubName      = "VWAN-Hub01"
$S2SGatewayName      = "VPN-S2S-Gateway"
$P2SGatewayName      = "VPN-P2S-Gateway"

$RadiusServerIP      = "192.168.1.5"        # NPS01
$RadiusSecret        = "azurelab"           # lab value only
$RootCertPath        = "C:\Users\Johnny\Downloads\P2SRootCert.cer"   # DER-encoded root certificate

$AdminUsername       = "azureadmin"
$AdminPassword       = Read-Host -Prompt "VM admin password" -AsSecureString
$AdminPasswordPlain  = [System.Net.NetworkCredential]::new("", $AdminPassword).Password

# ---------------------------------------------------------------------------
# 1. Resource groups
# ---------------------------------------------------------------------------
az group create --name $ResourceGroupVWAN   --location $Location
az group create --name $ResourceGroupOnPrem --location $Location

# ---------------------------------------------------------------------------
# 2. Virtual WAN, virtual hub and S2S gateway
# ---------------------------------------------------------------------------
az network vwan create `
    --name $VirtualWANName `
    --resource-group $ResourceGroupVWAN `
    --location $Location `
    --type Standard `
    --branch-to-branch-traffic true

# The hub takes around 30 minutes to deploy
az network vhub create `
    --name $VirtualHubName `
    --resource-group $ResourceGroupVWAN `
    --vwan $VirtualWANName `
    --address-prefix "10.3.0.0/16" `
    --location $Location `
    --sku Standard `
    --hub-routing-preference VpnGateway

az network vpn-gateway create `
    --name $S2SGatewayName `
    --resource-group $ResourceGroupVWAN `
    --vhub $VirtualHubName `
    --location $Location `
    --scale-unit 1

# ---------------------------------------------------------------------------
# 3. User VPN configurations and P2S gateway
# ---------------------------------------------------------------------------
# Certificate-based authentication over OpenVPN (Azure VPN Client)
az network vpn-server-config create `
    --resource-group $ResourceGroupVWAN `
    --name "CBA-OVPN-Config" `
    --protocols OpenVPN `
    --auth-types Certificate `
    --vpn-client-root-certs $RootCertPath

# RADIUS over IKEv2 (Windows built-in VPN client)
# The command needs an array of RADIUS servers. The first (placeholder) entry becomes the secondary server.
az network vpn-server-config create `
    --resource-group $ResourceGroupVWAN `
    --name "RADIUS-IKEv2-Config" `
    --protocols IkeV2 `
    --auth-types Radius `
    --radius-servers address="placeholder" secret="placeholder" score=1 `
    --radius-servers address=$RadiusServerIP secret=$RadiusSecret score=1

# RADIUS over OpenVPN (Azure VPN Client) - NPS01 needs PAP enabled for this one
az network vpn-server-config create `
    --resource-group $ResourceGroupVWAN `
    --name "RADIUS-OVPN-Config" `
    --protocols OpenVPN `
    --auth-types Radius `
    --radius-servers address="placeholder" secret="placeholder" score=1 `
    --radius-servers address=$RadiusServerIP secret=$RadiusSecret score=1

# The P2S gateway starts with CBA-OVPN-Config; each test switches it to the configuration it needs.
# It deploys in the background (--no-wait) while sections 4 and 5 run; section 6 waits for it.
$ConfigId = az network vpn-server-config show `
    --resource-group $ResourceGroupVWAN `
    --name "CBA-OVPN-Config" `
    --query id `
    --output tsv

az network p2s-vpn-gateway create `
    --resource-group $ResourceGroupVWAN `
    --vhub $VirtualHubName `
    --name $P2SGatewayName `
    --scale-unit 1 `
    --vpn-server-config $ConfigId `
    --address-space "172.16.1.0/24" `
    --no-wait

# ---------------------------------------------------------------------------
# 4. Simulated on-premises network, VMs and user-defined routes
# ---------------------------------------------------------------------------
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

# Route P2S client traffic (172.16.1.0/24) through VPN01.
# Attached before the VMs are created, so the subnets aren't updated while VMs are being added to them.
az network route-table create `
    --resource-group $ResourceGroupOnPrem `
    --name rt-onprem-to-vwan `
    --location $Location

az network route-table route create `
    --resource-group $ResourceGroupOnPrem `
    --route-table-name rt-onprem-to-vwan `
    --name To-VWAN-P2S `
    --address-prefix 172.16.1.0/24 `
    --next-hop-type VirtualAppliance `
    --next-hop-ip-address 192.168.1.6

az network vnet subnet update `
    --resource-group $ResourceGroupOnPrem `
    --vnet-name "Vnet-OnPrem" `
    --name "SharedServices" `
    --route-table rt-onprem-to-vwan

# Required for WEB01 to reach P2S clients
az network vnet subnet update `
    --resource-group $ResourceGroupOnPrem `
    --vnet-name "Vnet-OnPrem" `
    --name "WEB-Subnet" `
    --route-table rt-onprem-to-vwan

# VMs are created in parallel (--no-wait); nothing that follows needs them finished until section 6.
# Windows servers in SharedServices: name, image, static private IP
$WindowsServers = @(
    @{ Name = "DC01";  Image = "MicrosoftWindowsServer:WindowsServer:2022-datacenter-g2:latest"; IP = "192.168.1.4" },
    @{ Name = "NPS01"; Image = "MicrosoftWindowsServer:WindowsServer:2022-datacenter-g2:latest"; IP = "192.168.1.5" },
    @{ Name = "VPN01"; Image = "MicrosoftWindowsServer:WindowsServer:2025-datacenter-g2:latest"; IP = "192.168.1.6" }
)

foreach ($Server in $WindowsServers) {
    az vm create `
        --resource-group $ResourceGroupOnPrem `
        --name $Server.Name `
        --location $Location `
        --vnet-name "Vnet-OnPrem" `
        --subnet "SharedServices" `
        --image $Server.Image `
        --size Standard_B4ms `
        --private-ip-address $Server.IP `
        --public-ip-address "$($Server.Name)-PIP" `
        --admin-username $AdminUsername `
        --admin-password $AdminPasswordPlain `
        --no-wait
}

az vm create `
    --resource-group $ResourceGroupOnPrem `
    --name WEB01 `
    --location $Location `
    --vnet-name "Vnet-OnPrem" `
    --subnet "WEB-Subnet" `
    --image Ubuntu2204 `
    --size Standard_B1ms `
    --private-ip-address 192.168.2.4 `
    --public-ip-address WEB01-PIP `
    --admin-username $AdminUsername `
    --admin-password $AdminPasswordPlain `
    --no-wait

# ---------------------------------------------------------------------------
# 5. Spoke network and WEB02 (remote tenant - sign in to that tenant first)
# ---------------------------------------------------------------------------
az group create --name $ResourceGroupSpoke --location $Location

az network vnet create `
    --resource-group $ResourceGroupSpoke `
    --location $Location `
    --name "Vnet-Spoke01" `
    --address-prefixes "10.4.0.0/16" `
    --subnet-name "WEB-Subnet" `
    --subnet-prefixes "10.4.1.0/24"

az vm create `
    --resource-group $ResourceGroupSpoke `
    --name WEB02 `
    --location $Location `
    --vnet-name "Vnet-Spoke01" `
    --subnet "WEB-Subnet" `
    --image Ubuntu2204 `
    --size Standard_B1ms `
    --private-ip-address 10.4.1.4 `
    --public-ip-address WEB02-PIP `
    --admin-username $AdminUsername `
    --admin-password $AdminPasswordPlain

# The cross-tenant hub connection is made later, as described in the document.

# ---------------------------------------------------------------------------
# 6. VPN site and S2S connection (back in the hub tenant)
# ---------------------------------------------------------------------------
# Wait for the P2S gateway, so the hub isn't still updating when the S2S connection is added
az network p2s-vpn-gateway wait --created `
    --name $P2SGatewayName `
    --resource-group $ResourceGroupVWAN

# Wait for VPN01, whose public IP is needed for the VPN site
az vm wait --created `
    --name VPN01 `
    --resource-group $ResourceGroupOnPrem

# The VPN site's IP address is VPN01's public IP
$VPN01PublicIP = az network public-ip show `
    --resource-group $ResourceGroupOnPrem `
    --name VPN01-PIP `
    --query ipAddress `
    --output tsv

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
    --gateway-name $S2SGatewayName `
    --remote-vpn-site "OnPremises"

# Clear the plain-text password from the session
Remove-Variable AdminPasswordPlain

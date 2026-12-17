# Azure Point-to-Site VPN: RADIUS, Microsoft Entra ID and Multiple Authentication

This lab builds a point-to-site (P2S) VPN on a single Azure virtual network with a route-based VPN gateway. The Azure resources (the virtual network, the virtual machines and the VPN gateway) are already deployed with the Azure CLI, using [Point-to-Site-VPN-Authentication-Methods.ps1](scripts/Point-to-Site-VPN-Authentication-Methods.ps1); this document walks through the configuration in the portal, on the servers and in the VPN clients. It tests three ways for a laptop to sign in:

- **RADIUS:** an on-network domain controller and Network Policy Server (NPS) authenticate users against Active Directory.
- **Microsoft Entra ID:** users sign in with their Entra ID account through the Azure VPN Client.
- **Multiple authentication:** Microsoft Entra ID and certificate authentication are enabled on the same gateway, with one client profile for each.

**Result:** the laptop reaches the Web01 web server (10.60.1.4) over the VPN with each sign-in method.

## Architecture

<img width="1250" alt="Architecture: Vnet-Lab with the VPN gateway, DC01, NPS01 and Web01; the laptop connects over P2S and signs in with RADIUS, Microsoft Entra ID or a certificate" src="images/Point-to-Site-VPN-Authentication-Methods/architecture.png" />

## Azure Resources

| Item | Value |
| :--- | :--- |
| Resource group / region | `AzureLab`, UK South |
| VPN gateway | `VPNGW-P2S` (VpnGw1AZ, Generation1, route-based) |
| Gateway public IP | `PIP-VPNGW-P2S` |

## Virtual Network Spaces

| Resource Type | Resource Name / Subnet | CIDR Block |
| :--- | :--- | :--- |
| <img src="https://code.benco.io/icon-collection/azure-icons/Virtual-Networks.svg" width="20" height="20" align="center" alt="VNet"> **Virtual Network** | **`Vnet-Lab`** | **`10.60.0.0/16`** |
| &nbsp;&nbsp;&nbsp;↳ *Subnet* | `GatewaySubnet` | `10.60.255.0/27` |
| &nbsp;&nbsp;&nbsp;↳ *Subnet* | `Shared‑Services` | `10.60.2.0/24` |
| &nbsp;&nbsp;&nbsp;↳ *Subnet* | `Workload‑Subnet` | `10.60.1.0/24` |
| <img src="https://code.benco.io/icon-collection/azure-icons/Virtual-Network-Gateways.svg" width="20" height="20" align="center" alt="VNG"> **Virtual Network Gateway** | **P2S Client Pool** | **`172.16.201.0/24`** |

## Virtual Machines

| Server Name | IP Address | Purpose | Operating System | Subnet |
| :--- | :--- | :--- | :--- | :--- |
| <img src="https://code.benco.io/icon-collection/logos/windows.svg" width="20" height="20" align="center" alt="Windows"> **DC01** | `10.60.2.4` | Domain Controller (`azurelab.local`) | Windows Server 2022 Datacenter: Azure Edition Hotpatch | `Shared‑Services` |
| <img src="https://code.benco.io/icon-collection/logos/windows.svg" width="20" height="20" align="center" alt="Windows"> **NPS01** | `10.60.2.5` | Network Policy Server (RADIUS) | Windows Server 2022 Datacenter: Azure Edition Hotpatch | `Shared‑Services` |
| <img src="https://code.benco.io/icon-collection/logos/linux-tux-colour.svg" width="20" height="20" align="center" alt="Linux"> **Web01** | `10.60.1.4` | Web Server (nginx) | Ubuntu 22.04 | `Workload‑Subnet` |

## Contents

**Servers**

- [Domain Controller: DC01](#domain-controller-dc01)
- [Network Policy Server (RADIUS): NPS01](#network-policy-server-radius-nps01)
- [Web Server: Web01](#web-server-web01)

**Point-to-site authentication**

- [RADIUS Authentication](#radius-authentication)
- [Microsoft Entra ID Authentication](#microsoft-entra-id-authentication)
- [Multiple Authentication (Entra ID and Certificate)](#multiple-authentication-entra-id-and-certificate)

---

## Domain Controller: DC01

DC01 is the domain controller and DNS server for the `azurelab.local` lab domain. It hosts the user accounts and security group that the RADIUS server (NPS01) uses to authenticate point-to-site (P2S) VPN clients connecting through the VPN gateway.

| Setting | Value |
|---|---|
| Operating system | Windows Server 2022 Datacenter: Azure Edition Hotpatch |
| Hostname | DC01 |
| Static IP | 10.60.2.4 (set in Azure) |
| Default gateway | 10.60.2.1 |
| Domain (forest root) | azurelab.local |
| Azure virtual network | Vnet-Lab, subnet Shared-Services |
| Roles | Active Directory Domain Services, DNS Server |
| Account used to sign in | **azureadmin** (the local administrator) |

### Initial state of DC01

Starting point: DC01 is a standalone server in a workgroup with a static IP address.

<img width="1426" alt="Server Manager, Local Server: DC01 in a workgroup with static IP 10.60.2.4" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-00-server-manager-initial.png" />

### Install the AD DS and DNS roles

In **Add Roles and Features**, select **Active Directory Domain Services** and **DNS Server**. AD DS needs DNS to locate domain controllers, so both roles are installed together.

1. Select **Active Directory Domain Services** and **DNS Server**.
2. Click **Next** on the AD DS information page.
3. Click **Next** on the DNS Server information page.
4. Install and wait for the installation to succeed. The server isn't a domain controller yet, so the wizard links to **Promote this server to a domain controller**.

<sub><i>Scroll sideways to see all four steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="640" alt="Add Roles and Features: Active Directory Domain Services and DNS Server selected" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-01-roles-adds-dns-selected.png" />  <img width="640" alt="Add Roles and Features: Active Directory Domain Services information" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-02-adds-role-info.png" />  <img width="640" alt="Add Roles and Features: DNS Server information" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-03-dns-role-info.png" />  <img width="640" alt="Installation progress: succeeded on DC01, promote this server to a domain controller" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-04-install-succeeded.png" />
</pre>

### Promote DC01 to a domain controller

1. **Deployment Configuration:** add a new forest with the root domain `azurelab.local`. This is the first domain controller, so there is no existing domain to join.
2. **Domain Controller Options:** set the forest and domain functional level to Windows Server 2016, and keep **DNS server** and **Global Catalog** selected. The DSRM password is used for directory recovery.
3. **DNS Options:** the wizard warns that a DNS delegation can't be created. That's expected: there is no parent zone to delegate from, because `azurelab.local` is a private lab domain.
4. **Additional Options:** accept the NetBIOS name `AZURELAB`.
5. **Paths:** accept the default database, log and SYSVOL paths.
6. **Review Options:** review the selections.
7. **Prerequisites Check:** run the check, then select **Install**. The server restarts automatically when promotion finishes.

<sub><i>Scroll sideways to see all seven steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="640" alt="Deployment Configuration: add a new forest with root domain azurelab.local" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-05-deploy-new-forest.png" />  <img width="640" alt="Domain Controller Options: Windows Server 2016 functional levels, DNS server and Global Catalog" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-06-dc-options.png" />  <img width="640" alt="DNS Options: delegation warning" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-07-dns-options.png" />  <img width="640" alt="Additional Options: NetBIOS name AZURELAB" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-08-netbios-name.png" />  <img width="640" alt="Paths: default database, log and SYSVOL folders" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-09-paths.png" />  <img width="640" alt="Review Options" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-10-review-options.png" />  <img width="640" alt="Prerequisites Check passed" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-11-prereq-check.png" />
</pre>

After the restart, DC01 is a member of `azurelab.local`, and Server Manager shows the AD DS and DNS roles.

<img width="1426" alt="Server Manager after reboot: DC01 is a member of azurelab.local" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-12-server-manager-after-reboot.png" />

### Configure DNS

#### Forward lookup zone

Promotion creates the `azurelab.local` zone automatically, including a **Host (A)** record for DC01.

<img width="892" alt="DNS Manager: dc01 Host (A) record 10.60.2.4 in azurelab.local" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-13-dns-forward-zone-a-record.png" />

#### Reverse lookup zone

No reverse lookup zones exist yet. A reverse zone lets IP addresses resolve back to names, which `nslookup` and other tools rely on when troubleshooting.

<img width="754" alt="DNS Manager: no reverse lookup zones configured" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-14-dns-no-reverse-zone.png" />

In the **New Zone Wizard**:

1. **Zone Type:** create a new **primary zone** stored in Active Directory, so the zone replicates with AD rather than through separate zone transfers.
2. **Active Directory Zone Replication Scope:** replicate the zone to all DNS servers running on domain controllers in `azurelab.local`.
3. **Reverse Lookup Zone Name:** choose an **IPv4** reverse lookup zone.
4. **Network ID:** enter the network ID of the subnet DC01 sits in, `10.60.2`. The wizard turns this into the zone name `2.60.10.in-addr.arpa`.
5. **Dynamic Update:** allow only **secure dynamic updates**, so only authenticated domain members can register or change records.
6. **Completing the New Zone Wizard:** check the summary (`2.60.10.in-addr.arpa`, an Active Directory-integrated primary zone) and click **Finish**.

<sub><i>Scroll sideways to see all six steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="640" alt="New Zone Wizard: primary zone stored in Active Directory" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-15-new-zone-primary.png" />  <img width="640" alt="New Zone Wizard: replicate to all DNS servers on domain controllers in azurelab.local" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-16-new-zone-replication.png" />  <img width="640" alt="New Zone Wizard: IPv4 reverse lookup zone" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-17-new-zone-ipv4.png" />  <img width="640" alt="New Zone Wizard: network ID 10.60.2" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-18-new-zone-network-id.png" />  <img width="640" alt="New Zone Wizard: allow only secure dynamic updates" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-19-new-zone-dynamic-update.png" />  <img width="640" alt="Completing the New Zone Wizard: 2.60.10.in-addr.arpa" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-20-new-zone-complete.png" />
</pre>

#### PTR record for DC01

1. **Reverse lookup zone:** the new zone contains only its SOA and NS records. There is no PTR record for DC01 yet.
2. **DC01 Properties:** in the `azurelab.local` forward lookup zone, open DC01's existing A record, select **Update associated pointer (PTR) record** and apply. Windows creates the matching PTR record in the reverse zone.
3. **Reverse lookup zone:** the reverse zone now contains a PTR record mapping `10.60.2.4` to `dc01.azurelab.local`.

<sub><i>Scroll sideways to see all three steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="640" alt="DNS Manager: new reverse zone 2.60.10.in-addr.arpa with no PTR record yet" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-21-dns-reverse-zone-created.png" />  <img width="640" alt="DC01 Properties: Update associated pointer (PTR) record selected" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-22-dc01-update-ptr.png" />  <img width="640" alt="DNS Manager: PTR record 10.60.2.4 for dc01.azurelab.local" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-23-dns-ptr-record.png" />
</pre>

### Network configuration

#### Network adapter on DC01

DC01 uses its own IP address, `10.60.2.4`, as its preferred DNS server.

<img width="400" alt="IPv4 properties: static IP 10.60.2.4/24, gateway 10.60.2.1, preferred DNS 10.60.2.4" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-24-nic-ipv4-settings.png" />

> [!NOTE]
> **Static IP in Azure:** Microsoft recommends setting a VM's static private IP on the Azure network interface rather than inside the operating system. When it is also set in Windows, as here, it must match the address on the Azure NIC, otherwise connectivity to the VM can be lost.

#### Custom DNS on the Azure virtual network

In the Azure portal, set the DNS servers for **Vnet-Lab** to **Custom**, `10.60.2.4`. VMs on the network, including the RADIUS server, then use DC01 for DNS and can find the `azurelab.local` domain. VMs that are already running pick up the change after a restart, or once their DHCP lease renews.

<img width="1920" alt="Azure portal: Vnet-Lab DNS servers set to Custom, 10.60.2.4" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-25-azure-vnet-custom-dns.png" />

### Users and security group

Create an organisational unit (OU) named **AzureP2S** to hold the VPN accounts, so they can be managed separately from the default containers.

<img width="933" alt="Active Directory Users and Computers: new AzureP2S organisational unit" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-26-aduc-azurep2s-ou.png" />

Add the following accounts and group to the **AzureP2S** OU:

| Name | Type | Purpose |
|---|---|---|
| Admin User | User, member of *Domain Admins* | Signs in to NPS01 to register NPS in Active Directory |
| Azure-VPN-Group | Security group (global) | Controls which users the RADIUS server allows to connect to the P2S VPN |
| VPN User | User, member of *Azure-VPN-Group* | Test account for P2S VPN sign-in |

<img width="1005" alt="Active Directory Users and Computers: Admin User, Azure-VPN-Group and VPN User in AzureP2S" src="images/Point-to-Site-VPN-Authentication-Methods/dc01-27-aduc-users-and-group.png" />

> [!NOTE]
> For the purposes of this lab, **Admin User** has been granted **Domain Admins** membership.

## Network Policy Server (RADIUS): NPS01

NPS01 is the RADIUS server that authenticates point-to-site (P2S) VPN users connecting to the VPN gateway (VPNGW-P2S). Azure forwards each P2S sign-in to NPS01 from an address in **GatewaySubnet**. NPS01 then checks the user against Active Directory and a network policy before allowing or denying the connection.

**Prerequisites**

- DC01 is built and the **azurelab.local** domain is available.
- The **Azure-VPN-Group** security group exists in Active Directory and contains the users who will connect over P2S.
- The VPN gateway **VPNGW-P2S** is deployed in Vnet-Lab.

**Result:** NPS01 authenticates P2S VPN users who are members of Azure-VPN-Group, using EAP-MSCHAP v2.

| Setting | Value |
|---|---|
| Operating system | Windows Server 2022 Datacenter: Azure Edition Hotpatch |
| Hostname | NPS01 |
| Static IP | 10.60.2.5 (set in Azure) |
| Default gateway | 10.60.2.1 |
| DNS server | 10.60.2.4 (DC01) |
| Domain | azurelab.local |
| Azure virtual network | Vnet-Lab, subnet Shared-Services (10.60.2.0/24) |
| Roles | Network Policy and Access Services (NPS) |
| Account used to join the domain | **azureadmin** |
| Account used to sign in | **azurelab\admin.user** (also used to register NPS) |

Initial state of NPS01 in **Server Manager**, joined to `azurelab.local`:

<img width="1426" alt="Server Manager, Local Server: NPS01 in domain azurelab.local" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-01-server-manager-domain.png" />

> [!NOTE]
> **Static IP set after deployment?**
> If NPS01's network interface was changed to a static IP in Azure after the VM was deployed, Windows keeps its old DHCP lease until it renews. Restarting the network adapters is a quick way to pick up the new address:
>
> ```powershell
> Get-NetAdapter | Restart-NetAdapter
> ```
>
> This briefly drops the network connection, so an RDP session disconnects and reconnects.

### Install the Network Policy and Access Services role

1. Open **Add Roles and Features**. The starting state of the server roles is shown first.
2. Select **Network Policy and Access Services**.
3. Click **Next** on the Network Policy and Access Services information page.
4. Install and wait for the installation to succeed.

<sub><i>Scroll sideways to see all four steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="640" alt="Add Roles and Features: Select server roles, initial state" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-02-select-server-roles.png" />  <img width="640" alt="Add Roles and Features: Network Policy and Access Services selected" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-03-roles-npas-selected.png" />  <img width="640" alt="Add Roles and Features: Network Policy and Access Services information" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-04-npas-info.png" />  <img width="640" alt="Installation progress: succeeded on NPS01" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-05-installation-progress.png" />
</pre>

### Register NPS in Active Directory

Registering NPS01 adds it to the **RAS and IAS Servers** group in Active Directory. NPS can then read users' dial-in properties when it authenticates them.

#### Make admin.user a local administrator

NPS is registered while signed in as **azurelab\admin.user**, so that account needs local administrator rights on NPS01. In **Computer Management > Local Users and Groups > Groups**, open **Administrators** and add **AZURELAB\admin.user** as a member. Then sign out and sign back in to NPS01 as **azurelab\admin.user**, so the new membership takes effect.

<img width="987" alt="Computer Management: Administrators Properties with AZURELAB\admin.user added as a member" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-06-local-groups-administrators.png" />

#### Register the server

Open the **Network Policy Server** console. Right-click **NPS (Local)** and select **Register server in Active Directory**.

<img width="1070" alt="NPS context menu: Register server in Active Directory" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-07-register-server-menu.png" />

<table>
<tr valign="top"><td>Click <b>OK</b> to authorise NPS01 to read users' dial-in properties from azurelab.local.</td><td>NPS01 is now authorised. Click <b>OK</b>.</td></tr>
<tr valign="top"><td><img width="382" alt="Network Policy Server: authorize this computer to read dial-in properties" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-08-register-confirm.png" /></td><td><img width="409" alt="Network Policy Server: computer is now authorized" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-09-register-success.png" /></td></tr>
</table>

### Initial state of NPS01

Before configuration there are no RADIUS clients, and only the two default network policies, which both deny access.

1. **RADIUS Clients:** none configured.
2. **Network Policies:** the two default policies only.

<sub><i>Scroll sideways to see both screenshots. Click either to open it at full size.</i></sub>

<pre>
<img width="900" alt="NPS console: RADIUS Clients, none configured" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-10-radius-clients-initial.png" />  <img width="900" alt="NPS console: Network Policies, default policies only" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-11-network-policies-initial.png" />
</pre>

### Create the network policy

In the NPS console, right-click **Network Policies** and select **New**.

1. Name the policy **AzureP2S** and set **Type of network access server** to **Remote Access Server(VPN-Dial up)**.
2. Add a **User Groups** condition for **AZURELAB\Azure-VPN-Group**, so the policy only applies to members of that group.
3. Select **Access granted**.
4. Add **Microsoft: Secured password (EAP-MSCHAP v2)** as the EAP type. Untick all of the less secure authentication methods.
5. Configure Constraints: leave the defaults.
6. Configure Settings: leave the defaults.
7. Review the summary and click **Finish**. The new policy is placed above the two default Deny Access policies in the processing order, so it is evaluated first.

<sub><i>Scroll sideways to see all seven steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="682" alt="New Network Policy: policy name, type of network access server Remote Access Server(VPN-Dial up)" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-12-np-name.png" />  <img width="682" alt="New Network Policy: User Groups condition AZURELAB\Azure-VPN-Group" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-13-np-conditions.png" />  <img width="682" alt="New Network Policy: Access granted" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-14-np-access-granted.png" />  <img width="682" alt="New Network Policy: EAP-MSCHAP v2 only, less secure methods unticked" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-15-np-auth-methods.png" />  <img width="682" alt="New Network Policy: Configure Constraints" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-16-np-constraints.png" />  <img width="682" alt="New Network Policy: Configure Settings" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-17-np-settings.png" />  <img width="682" alt="Completing New Network Policy" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-18-np-complete.png" />
</pre>

The **AzureP2S** policy appears under **Network Policies**.

<img width="1145" alt="NPS console: Network Policies listing AzureP2S first (processing order 1), Grant Access, source Remote Access Server(VPN-Dial up)" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-19-network-policies.png" />

### Add the RADIUS client

The VPN gateway sends RADIUS requests from an address in **GatewaySubnet**. 

| Friendly name | Address |
|---|---|
| AzureP2S | 10.60.255.0/27 |

Right-click **RADIUS Clients** and select **New**. Then select **Manual** and enter the same shared secret as in the Azure RADIUS server configuration. The secret must match exactly on both sides.

<img width="454" alt="New RADIUS Client: AzureP2S, address 10.60.255.0/27" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-20-radius-client.png" />

The client now appears under RADIUS Clients.

<img width="1000" alt="NPS console: RADIUS Clients, AzureP2S 10.60.255.0/27" src="images/Point-to-Site-VPN-Authentication-Methods/nps01-21-radius-clients-added-compact.png" />

## Web Server: Web01

Web01 is an nginx web server in the workload subnet of Vnet-Lab. It serves a customised default page that shows its own hostname, so it's obvious which server answered a request when testing from a P2S VPN client.

**Prerequisites**

- The Web01 Linux VM is deployed and reachable over SSH as **azureadmin**.

**Result:** Web01 runs nginx and serves a page that names the server.

| Setting | Web01 |
|---|---|
| Operating system | Ubuntu 22.04 |
| IP address | 10.60.1.4 |
| VNet / subnet | Vnet-Lab / Workload-Subnet (10.60.1.0/24) |
| Web server | nginx |

### Install nginx

Run on **Web01**:

```bash
sudo apt update
sudo apt install -y nginx
```

### Customise the default page

The command below overwrites nginx's default page. The heredoc is deliberately left unquoted (`<<EOF`, not `<<'EOF'`), so the shell replaces `$(hostname)` with the server's real name when the file is written.

```bash
sudo tee /var/www/html/index.html > /dev/null <<EOF
<!DOCTYPE html>
<html>
<head>
    <title>On Premises Compute</title>
</head>
<body style="font-family: Arial; text-align: center;">
    <p>Served by VM:</p>
    <h2>$(hostname)</h2>
</body>
</html>
EOF
```

## RADIUS Authentication

Point-to-site clients sign in with their Active Directory account. The gateway passes each sign-in to NPS01, which checks it against Active Directory and the AzureP2S network policy.

### Configure the gateway for RADIUS

In the Azure portal, open **VPNGW-P2S** > **Point-to-site configuration** and set the following, then click **Save**:

| Setting | Value |
|---|---|
| Address pool | 172.16.201.0/24 |
| Tunnel type | IKEv2 and OpenVPN (SSL) |
| Authentication type | RADIUS authentication |
| Primary Server IP address | 10.60.2.5 (NPS01) |
| Primary Server secret | **azurelab**, the same shared secret as on the NPS RADIUS client |

VPN clients get an address from the pool, and the gateway sends their sign-ins to NPS01 for authentication. Once saved, **Download VPN client** gives the client profiles used in the next sections.

<img width="1335" alt="Azure portal: VPNGW-P2S point-to-site configuration with RADIUS authentication, primary server 10.60.2.5" src="images/Point-to-Site-VPN-Authentication-Methods/gw-01-azure-p2s-radius-config.png" />

### Connect with the Windows VPN client (IKEv2)

This test connects the laptop to the VPN gateway (**VPNGW-P2S**) with the built-in **Windows VPN client** over **IKEv2**, giving it access to Vnet-Lab. Sign-in is handled by the RADIUS server (NPS01) using EAP-MSCHAP v2. The test then reaches Web01 in the Workload-Subnet.

**Prerequisites**

- NPS01 is set up as the RADIUS server (see [NPS01](#network-policy-server-radius-nps01)).
- The gateway is configured for RADIUS (see [Configure the gateway for RADIUS](#configure-the-gateway-for-radius)).
- Web01 (10.60.1.4) is running nginx (see [Web01](#web-server-web01)).

**Result:** the laptop reaches Web01 (10.60.1.4) over P2S.

| Test component | Details |
|---|---|
| VPN gateway | VPNGW-P2S, RADIUS authentication |
| Client | Windows VPN client (IKEv2) |
| User | vpn.user, domain azurelab.local |
| Laptop | P2S address from 172.16.201.0/24 |
| Web01 | 10.60.1.4, Workload-Subnet |
| NPS01 authentication method | EAP-MSCHAP v2 |

#### Install and connect

Download the VPN client and run **VpnClientSetupAmd64.exe** from the **WindowsAmd64** folder:

```
C:\Users\Johnny\Downloads\VPNGW-P2S\WindowsAmd64\VpnClientSetupAmd64.exe
```

The **VPNGW-P2S** connection appears in Windows VPN settings:

<img width="1650" alt="Windows Settings: VPNGW-P2S VPN connection, not connected" src="images/Point-to-Site-VPN-Authentication-Methods/vpn-01-windows-vpn-settings.png" />

Connect as **vpn.user** in the domain **azurelab.local**:

<img width="344" alt="VPNGW-P2S sign-in: vpn.user, azurelab.local" src="images/Point-to-Site-VPN-Authentication-Methods/vpn-02-windows-vpn-connect.png" />

The **VPNGW-P2S** connection now shows **Connected**:

<img width="1650" alt="Windows Settings: VPNGW-P2S connected" src="images/Point-to-Site-VPN-Authentication-Methods/vpn-03-windows-vpn-settings-connected.png" />

#### Test connectivity to Web01

> [!NOTE]
> **ICMP:** ping and traceroute need ICMP allowed inbound on the target. A firewall rule was added for this.

**From the laptop to Web01 (10.60.1.4):**

- `tracert 10.60.1.4` reaches **web01.internal.cloudapp.net** in a single hop, through the VPN gateway.
- `curl 10.60.1.4` returns the nginx page served by **Web01**.

<img width="1024" alt="Command Prompt: tracert and curl to Web01 10.60.1.4" src="images/Point-to-Site-VPN-Authentication-Methods/vpn-04-radius-test-tracert-curl.png" />

### Connect with the Azure VPN Client (OpenVPN)

This test uses the same prerequisites, user and Web01 target as the [IKEv2 test](#connect-with-the-windows-vpn-client-ikev2), but connects with the **Azure VPN Client** over **OpenVPN**. With OpenVPN the gateway sends sign-ins to NPS01 using PAP, which isn't enabled on NPS01 at first, so the first connection fails; the failure and the fix are shown below.

**Result:** after PAP is enabled on NPS01's network policy, the laptop reaches Web01 (10.60.1.4) over P2S.

| Test component | Details |
|---|---|
| Client | Azure VPN Client (OpenVPN) |
| Laptop | P2S 172.16.201.2 |
| NPS01 authentication method | PAP (enabled during this test) |

#### Configure the Azure VPN Client

Open the Azure VPN Client and click **+** to add a profile.

<img width="1098" alt="Azure VPN Client: no connections, + highlighted" src="images/Point-to-Site-VPN-Authentication-Methods/oc-01-azure-vpn-client-open.png" />

Open **azurevpnconfig.xml** from the downloaded VPN client configuration package (`C:\Users\Johnny\Downloads\VPNGW-P2S\AzureVPN\azurevpnconfig.xml`) in a browser to view its contents. The highlighted entries are the ones the client uses.

<img width="1000" alt="azurevpnconfig.xml with the fields used by the Azure VPN Client highlighted" src="images/Point-to-Site-VPN-Authentication-Methods/oc-02-azurevpnconfig-xml.png" />

Fill in the client's fields using the values from the file. The fields marked with yellow corner brackets aren't in the file:

- **Server Validation > Certificate Information:** Microsoft's documentation gives two choices, **DigiCert Global Root G2** or **DigiCert Global Root CA**. This lab uses **DigiCert Global Root G2**.
- **Username:** `azurelab.local\vpn.user`, plus its **Password**.

<img width="1232" alt="Azure VPN Client: connection filled in from azurevpnconfig.xml, username and password entered" src="images/Point-to-Site-VPN-Authentication-Methods/oc-05-azure-vpn-client-filled.png" />

Click **Save**, then **Connect**.

<img width="1251" alt="Azure VPN Client: VPNGW-P2S saved" src="images/Point-to-Site-VPN-Authentication-Methods/oc-06-azure-vpn-client-radius-saved.png" />

#### First connection fails

The connection fails. The client only reports **Server did not respond properly to VPN Control Packets**, which doesn't name the cause; the real reason is logged on NPS01.

<img width="1251" alt="Azure VPN Client: VPNGW-P2S failed, Server did not respond properly to VPN Control Packets" src="images/Point-to-Site-VPN-Authentication-Methods/oc-04-azure-vpn-client-radius-failed-retimed.png" />

#### Troubleshoot on NPS01

On NPS01, open **Event Viewer > Custom Views > Server Roles > Network Policy and Access Services**. The failed sign-in is logged as event **6273** (Network Policy Server denied access to a user).

<img width="1563" alt="Event Viewer on NPS01: event 6273, Network Policy Server denied access to a user" src="images/Point-to-Site-VPN-Authentication-Methods/oc-03-nps-event-6273-pap-retimed.png" />

The event details, with the two lines that explain the failure highlighted:

```diff
 Network Policy Server denied access to a user.

 User:
     Security ID:                    AZURELAB\vpn.user
     Account Name:                   azurelab\vpn.user
     Account Domain:                 AZURELAB
     Fully Qualified Account Name:   AZURELAB\vpn.user

 Client Machine:
     Security ID:                    NULL SID
     Account Name:                   -
     Fully Qualified Account Name:   -
     Called Station Identifier:      4.234.91.58
     Calling Station Identifier:     x.x.x.x

 NAS:
     NAS IPv4 Address:               10.60.255.5
     NAS IPv6 Address:               -
     NAS Identifier:                 azuregateway-3fe90072-52b7-4189-9d0b-26d1835ff042-8af6ddf1e03e.vpn.azure.com
     NAS Port-Type:                  Virtual
     NAS Port:                       -

 RADIUS Client:
     Client Friendly Name:           AzureP2S
     Client IP Address:              10.60.255.5

 Authentication Details:
     Connection Request Policy Name: Virtual Private Network (VPN) Connections
     Network Policy Name:            AzureP2S
     Authentication Provider:        Windows
     Authentication Server:          NPS01.azurelab.local
-    Authentication Type:            PAP
     EAP Type:                       -
     Account Session Identifier:     -
     Logging Results:                Accounting information was written to the local log file.
     Reason Code:                    66
-    Reason:                         The user attempted to use an authentication method that is not enabled on the matching network policy.
```

With OpenVPN, the gateway can only send the sign-in to NPS using PAP, but the network policy only allows EAP-MSCHAP v2.

#### Enable PAP on NPS01

Open the network policy **AzureP2S**, go to **Constraints > Authentication Methods**, tick **Unencrypted authentication (PAP, SPAP)** and click **OK**.

> [!NOTE]
> PAP is weaker than EAP-MSCHAP v2: the gateway sends the user's password to NPS, hidden only by the RADIUS shared secret.

<img width="724" alt="AzureP2S network policy Constraints, Authentication Methods: Unencrypted authentication (PAP, SPAP) enabled" src="images/Point-to-Site-VPN-Authentication-Methods/pap-02-np-constraints-pap.png" />

#### Reconnect after enabling PAP

After PAP is enabled, **Connect** is clicked again and the connection succeeds.

Once connected, the client receives its VPN IP address and the VPN routes from the gateway:

| VPN route | What it is |
|---|---|
| 10.60.0.0/16 | Vnet-Lab (DC01, NPS01, Web01) |
| 172.16.201.0/24 | P2S client address pool |

<img width="1251" alt="Azure VPN Client: connected, VPN IP address 172.16.201.2 and VPN routes highlighted" src="images/Point-to-Site-VPN-Authentication-Methods/oc-07-azure-vpn-client-radius-connected-retimed.png" />

#### Test connectivity to Web01

> [!NOTE]
> **ICMP:** ping and traceroute need ICMP allowed inbound on the target. A firewall rule was added for this.

**From the laptop to Web01 (10.60.1.4):**

- `tracert 10.60.1.4` reaches **web01.internal.cloudapp.net** in a single hop, through the VPN gateway.
- `curl 10.60.1.4` returns the nginx page served by **Web01**.

<img width="800" alt="Laptop: tracert and curl to Web01 10.60.1.4" src="images/Point-to-Site-VPN-Authentication-Methods/oc-08-radius-ovpn-test-tracert-curl.png" />

## Microsoft Entra ID Authentication

Point-to-site clients sign in with their Microsoft Entra ID account instead of an Active Directory account, so NPS01 isn't involved. The Azure VPN Client signs the user in to Entra ID and presents the resulting token to the gateway over OpenVPN.

The email address and UPN below are for illustration only.

**Entra ID tenant**

- **Owner:** `azurelab@outlook.com`
- **vpn.user:** native
- **UPN:** `vpn.user@azurelaboutlook.onmicrosoft.com`

**Prerequisites**

- A Microsoft Entra tenant, with Global Administrator access
- A user account created in Entra ID
- The gateway configured for the **OpenVPN** tunnel type
- Users connecting with the Azure VPN Client (not the native Windows VPN client)

### Configure the gateway for Entra ID

In the Azure portal, open **VPNGW-P2S** > **Point-to-site configuration**. The address pool (172.16.201.0/24) stays as it was for RADIUS; set the following, then click **Save**:

| Setting | Value |
|---|---|
| Tunnel type | OpenVPN (SSL), as Entra ID authentication supports OpenVPN only |
| Authentication type | Microsoft Entra ID |
| Tenant | `https://login.microsoftonline.com/{TenantID}` |
| Audience | `c632b3df-fb67-4d84-bdcf-b95ad541b5c8` |
| Issuer | `https://sts.windows.net/{Microsoft ID Entra Tenant ID}/` |

The tenant, audience and issuer follow the formats in [Configure VPN](https://learn.microsoft.com/en-us/azure/vpn-gateway/point-to-site-entra-gateway#configure-vpn) on Microsoft Learn.

<img width="1335" alt="Azure portal: point-to-site configuration with Save, tunnel type, authentication type, tenant, audience and issuer highlighted" src="images/Point-to-Site-VPN-Authentication-Methods/en-01-azure-p2s-entra-config-highlighted.png" />

Once saved, **Download VPN client** gives a new profile package with the Entra ID settings; the earlier RADIUS package no longer matches the gateway. It's saved here as `vpnclientconfiguration-EntraID`.

### Connect with the Azure VPN Client (OpenVPN)

Open the Azure VPN Client and click **+** to add a profile.

<img width="1251" alt="Azure VPN Client: no connections, + highlighted" src="images/Point-to-Site-VPN-Authentication-Methods/en-04-entra-vpn-client-add.png" />

Open **azurevpnconfig.xml** from the downloaded VPN client configuration package (`C:\Users\Johnny\Downloads\vpnclientconfiguration-EntraID\AzureVPN\azurevpnconfig.xml`) in a browser to view its contents. The highlighted entries are the ones the client uses.

<img width="1040" alt="azurevpnconfig.xml for Entra ID" src="images/Point-to-Site-VPN-Authentication-Methods/en-02-azure-vpn-xml-entra.png" />

Fill in the client's fields using the values from the file. The field marked with yellow corner brackets isn't in the file:

- **Server Validation > Certificate Information:** Microsoft's documentation gives two choices, **DigiCert Global Root G2** or **DigiCert Global Root CA**. This lab uses **DigiCert Global Root G2**.

<img width="1251" alt="Azure VPN Client: Entra ID connection filled in" src="images/Point-to-Site-VPN-Authentication-Methods/en-03-entra-vpn-client-filled.png" />

Click **Save**, then **Connect**.

<img width="1251" alt="Azure VPN Client: VPNGW-P2S saved with Microsoft Entra ID" src="images/Point-to-Site-VPN-Authentication-Methods/en-05-entra-vpn-client-saved.png" />

<table>
<tr valign="top"><td>Sign in as <b>vpn.user</b>.</td><td>Choose whether to sign in to all apps and websites on this device.</td></tr>
<tr valign="top"><td><img width="652" alt="Microsoft sign-in: vpn.user" src="images/Point-to-Site-VPN-Authentication-Methods/en-07-entra-sign-in.png" /></td><td><img width="652" alt="Sign in to all apps and websites on this device?" src="images/Point-to-Site-VPN-Authentication-Methods/en-08-entra-sign-in-all-apps.png" /></td></tr>
</table>

Once connected, the client receives its VPN IP address and the VPN routes from the gateway:

| VPN route | What it is |
|---|---|
| 10.60.0.0/16 | Vnet-Lab (DC01, NPS01, Web01) |
| 172.16.201.0/24 | P2S client address pool |

<img width="1251" alt="Azure VPN Client: VPNGW-P2S connected with Microsoft Entra ID, VPN IP address and VPN routes highlighted" src="images/Point-to-Site-VPN-Authentication-Methods/en-06-entra-vpn-client-connected.png" />

#### Test connectivity to Web01

> [!NOTE]
> **ICMP:** ping and traceroute need ICMP allowed inbound on the target. A firewall rule was added for this.

**From the laptop to Web01 (10.60.1.4):**

- `tracert 10.60.1.4` reaches **web01.internal.cloudapp.net** in a single hop, through the VPN gateway.
- `curl 10.60.1.4` returns the nginx page served by **Web01**.

<img width="800" alt="Command Prompt: tracert and curl to Web01 10.60.1.4" src="images/Point-to-Site-VPN-Authentication-Methods/en-09-entra-test-tracert-curl.png" />

## Multiple Authentication (Entra ID and Certificate)

With **Microsoft Entra ID** and **Azure certificate** authentication both enabled, the gateway accepts either sign-in. The downloaded package has one profile for each method, and each becomes its own connection in the Azure VPN Client.

**Prerequisites**

- The Entra ID settings from [Microsoft Entra ID authentication](#microsoft-entra-id-authentication)
- A root certificate for the gateway and a client certificate on the laptop (created below)

**Result:** the laptop reaches Web01 (10.60.1.4) with each profile in turn.

### Prepare the certificates

#### Root certificate

The root certificate is created in the current user's certificate store. Its public key is exported and uploaded to the gateway's point-to-site configuration.

```powershell
$params = @{
    Type = 'Custom'
    Subject = 'CN=P2SRootCert'
    KeySpec = 'Signature'
    KeyExportPolicy = 'Exportable'
    KeyUsage = 'CertSign'
    KeyUsageProperty = 'Sign'
    KeyLength = 2048
    HashAlgorithm = 'sha256'
    NotAfter = (Get-Date).AddMonths(24)
    CertStoreLocation = 'Cert:\CurrentUser\My'
}
$cert = New-SelfSignedCertificate @params
```

#### Child certificate

The child certificate is signed by the root and stays in the certificate store of each device that connects. It's what the client presents when making the P2S connection.

```powershell
$params = @{
    Type = 'Custom'
    Subject = 'CN=P2SChildCert'
    DnsName = 'P2SChildCert'
    KeySpec = 'Signature'
    KeyExportPolicy = 'Exportable'
    KeyLength = 2048
    HashAlgorithm = 'sha256'
    NotAfter = (Get-Date).AddMonths(18)
    CertStoreLocation = 'Cert:\CurrentUser\My'
    Signer = $cert
    TextExtension = @(
        '2.5.29.37={text}1.3.6.1.5.5.7.3.2')
}
New-SelfSignedCertificate @params
```

Both certificates appear under **Certificates - Current User > Personal > Certificates**.

<img width="1156" alt="certmgr: P2SRootCert and P2SChildCert in Personal certificates" src="images/Point-to-Site-VPN-Authentication-Methods/ma-02-certmgr-p2s-certs.png" />

#### Export the root certificate

Export **P2SRootCert** without its private key, in **Base-64 encoded X.509 (.CER)** format.

<table>
<tr valign="top"><td>Select <b>No, do not export the private key</b>.</td><td>Select <b>Base-64 encoded X.509 (.CER)</b>.</td></tr>
<tr valign="top"><td><img width="535" alt="Certificate Export Wizard: do not export the private key" src="images/Point-to-Site-VPN-Authentication-Methods/ma-03-export-no-private-key.png" /></td><td><img width="535" alt="Certificate Export Wizard: Base-64 encoded X.509 (.CER)" src="images/Point-to-Site-VPN-Authentication-Methods/ma-04-export-base64-format.png" /></td></tr>
</table>

The resulting **P2SRootCert.cer** file is plain text. The lines between `-----BEGIN CERTIFICATE-----` and `-----END CERTIFICATE-----` are the root certificate's public key:

<img width="586" alt="Notepad: P2SRootCert.cer in Base-64, certificate data highlighted" src="images/Point-to-Site-VPN-Authentication-Methods/ma-05-p2srootcert-notepad.png" />

### Configure the gateway for multiple authentication

In the Azure portal, open **VPNGW-P2S** > **Point-to-site configuration**. The address pool, tunnel type and Entra ID settings stay as they were for the previous Entra ID test; set the following, then click **Save**:

| Setting | Value |
|---|---|
| Authentication type | Azure certificate and Microsoft Entra ID (shown as **2 selected**) |
| Root certificate name | P2SRootCert |
| Public certificate data | The root certificate text from [Export the root certificate](#export-the-root-certificate) |

<img width="1560" alt="Azure portal: point-to-site configuration with Save, authentication type (2 selected) and the P2SRootCert root certificate highlighted" src="images/Point-to-Site-VPN-Authentication-Methods/ma-01-azure-p2s-multi-auth-config-highlighted.png" />

Once saved, select **Download VPN configuration package** to get the profile package for the new authentication types.

With both authentication types on the gateway, the downloaded profile has two files in `C:\Users\Johnny\Downloads\vpnclientconfiguration-Multi-Auth\AzureVPN`, one for each method:

- `azurevpnconfig_aad.xml` (Microsoft Entra ID)
- `azurevpnconfig_cert.xml` (Azure certificate)

### Connect with Entra ID

Open the Azure VPN Client and click **+** to import `azurevpnconfig_aad.xml`.

<img width="1251" alt="Azure VPN Client: no connections, + highlighted" src="images/Point-to-Site-VPN-Authentication-Methods/ma-06-multi-auth-client-add.png" />

The fields are automatically populated. The connection name is adjusted to **VPNGW-P2S-EID** so the two P2S connection profiles can be told apart. Click **Save**:

<img width="1211" alt="Azure VPN Client: VPNGW-P2S-EID Entra ID connection filled in" src="images/Point-to-Site-VPN-Authentication-Methods/ma-07-multi-auth-entra-filled.png" />

The connection is saved. Click **Connect**:

<img width="1211" alt="Azure VPN Client: VPNGW-P2S-EID saved (Entra ID profile)" src="images/Point-to-Site-VPN-Authentication-Methods/ma-08-multi-auth-entra-saved.png" />

<table>
<tr valign="top"><td>Sign in as <b>vpn.user</b>.</td><td>Choose whether to sign in to all apps and websites on this device.</td></tr>
<tr valign="top"><td><img width="652" alt="Microsoft sign-in: vpn.user" src="images/Point-to-Site-VPN-Authentication-Methods/en-07-entra-sign-in.png" /></td><td><img width="652" alt="Sign in to all apps and websites on this device?" src="images/Point-to-Site-VPN-Authentication-Methods/en-08-entra-sign-in-all-apps.png" /></td></tr>
</table>

Once connected, the client receives its VPN IP address and the VPN routes from the gateway:

| VPN route | What it is |
|---|---|
| 10.60.0.0/16 | Vnet-Lab (DC01, NPS01, Web01) |
| 172.16.201.0/24 | P2S client address pool |

<img width="1211" alt="Azure VPN Client: VPNGW-P2S-EID connected with Microsoft Entra ID, VPN IP address and VPN routes highlighted" src="images/Point-to-Site-VPN-Authentication-Methods/ma-09-multi-auth-entra-connected.png" />

#### Test connectivity to Web01

> [!NOTE]
> **ICMP:** ping and traceroute need ICMP allowed inbound on the target. A firewall rule was added for this.

**From the laptop to Web01 (10.60.1.4):**

- `tracert 10.60.1.4` reaches **web01.internal.cloudapp.net** in a single hop, through the VPN gateway.
- `curl 10.60.1.4` returns the nginx page served by **Web01**.

<img width="800" alt="Command Prompt: tracert and curl to Web01 10.60.1.4" src="images/Point-to-Site-VPN-Authentication-Methods/ma-10-multi-auth-entra-test.png" />

### Connect with a certificate

Click **+** again to import `azurevpnconfig_cert.xml`.

The fields are automatically populated. The connection name is adjusted to **VPNGW-P2S-CBA** so the two P2S connection profiles can be told apart. Under **Certificate Information**, the client lists the certificates in the Windows certificate store (**Certificates - Current User > Personal**), so **P2SChildCert** must be installed there first (see [Prepare the certificates](#prepare-the-certificates)). Click **Save**:

<img width="1211" alt="Azure VPN Client: VPNGW-P2S-CBA certificate connection filled in" src="images/Point-to-Site-VPN-Authentication-Methods/ma-11-multi-auth-cba-filled.png" />

The connection is saved. Click **Connect**:

<img width="1211" alt="Azure VPN Client: VPNGW-P2S-CBA saved (certificate profile)" src="images/Point-to-Site-VPN-Authentication-Methods/ma-12-multi-auth-cba-saved.png" />

Once connected, the client receives its VPN IP address and the VPN routes from the gateway:

| VPN route | What it is |
|---|---|
| 10.60.0.0/16 | Vnet-Lab (DC01, NPS01, Web01) |
| 172.16.201.0/24 | P2S client address pool |

<img width="1211" alt="Azure VPN Client: VPNGW-P2S-CBA connected with a certificate, VPN IP address and VPN routes highlighted" src="images/Point-to-Site-VPN-Authentication-Methods/ma-13-multi-auth-cba-connected.png" />

#### Test connectivity to Web01

> [!NOTE]
> **ICMP:** ping and traceroute need ICMP allowed inbound on the target. A firewall rule was added for this.

**From the laptop to Web01 (10.60.1.4):**

- `tracert 10.60.1.4` reaches **web01.internal.cloudapp.net** in a single hop, through the VPN gateway.
- `curl 10.60.1.4` returns the nginx page served by **Web01**.

<img width="800" alt="Command Prompt: tracert and curl to Web01 10.60.1.4" src="images/Point-to-Site-VPN-Authentication-Methods/ma-14-multi-auth-cba-test.png" />

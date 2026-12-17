# Azure Virtual WAN: Hybrid Hub-and-Spoke with S2S and P2S VPN

This lab builds an Azure Virtual WAN hub-and-spoke network and connects it to a simulated on-premises network, with remote users connecting over point-to-site (P2S) VPN. The Azure resources are deployed with the Azure CLI, using [OnPremises.ps1](scripts/Hybrid-Networking-with-Azure-Virtual-WAN/OnPremises.ps1), [VWAN.ps1](scripts/Hybrid-Networking-with-Azure-Virtual-WAN/VWAN.ps1) and [Spoke.ps1](scripts/Hybrid-Networking-with-Azure-Virtual-WAN/Spoke.ps1); this document walks through them in the portal and on the servers to document how the lab fits together.

- **Hub:** a Virtual WAN hub with a site-to-site (S2S) VPN gateway and a P2S User VPN gateway.
- **On-premises:** simulated in Azure, with a domain controller, a RADIUS server, a VPN server and a web server.
- **Site-to-site tunnel:** the on-premises end is implemented with Windows Server 2025 and its Routing and Remote Access (RRAS) routing capabilities, rather than a virtual network connection to the hub or an Azure VPN gateway. This choice was made to test Microsoft's Windows Server VPN offering.
- **Spoke:** a VNet in a remote tenant, connected to the hub cross-tenant and hosting a second web server.
- **P2S authentication:** certificate-based authentication, and RADIUS against Active Directory, over both IKEv2 and OpenVPN.

The end-to-end tests connect a laptop over P2S and reach the web servers on-premises and in the spoke.

## Architecture

<img width="1250" alt="Architecture: Virtual WAN hub with S2S and P2S gateways, simulated on-premises network connected over S2S through VPN01, P2S client, and a spoke VNet in a remote tenant" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/architecture.png" />

## Virtual Network Spaces

| Resource Type | Resource Name / Subnet | CIDR Block | Environment | Tenant |
| :--- | :--- | :--- | :--- | :--- |
| <img src="https://code.benco.io/icon-collection/azure-icons/Virtual-Networks.svg" width="20" height="20" align="center" alt="VNet"> **On-Premises VNet** | **`Vnet-OnPrem`** | **`192.168.0.0/16`** | On-Premises | Tenant A |
| &nbsp;&nbsp;&nbsp;↳ *Subnet* | `SharedServices` | `192.168.1.0/24` | On-Premises | Tenant A |
| &nbsp;&nbsp;&nbsp;↳ *Subnet* | `WEB-Subnet` | `192.168.2.0/24` | On-Premises | Tenant A |
| <img src="https://code.benco.io/icon-collection/azure-icons/Virtual-WANs.svg" width="20" height="20" align="center" alt="VWAN"> **Virtual Hub (Private Address Space)** | **`VWAN-Hub01`** | **`10.3.0.0/16`** | Virtual WAN hub | Tenant B |
| <img src="https://code.benco.io/icon-collection/azure-icons/Virtual-WANs.svg" width="20" height="20" align="center" alt="VWAN"> **P2S Client Pool** | *N/A* | **`172.16.1.0/24`** | Virtual WAN hub | Tenant B |
| <img src="https://code.benco.io/icon-collection/azure-icons/Virtual-Networks.svg" width="20" height="20" align="center" alt="VNet"> **Spoke 01 VNet** | **`Vnet-Spoke01`** | **`10.4.0.0/16`** | Spoke 01 | Tenant A |
| &nbsp;&nbsp;&nbsp;↳ *Subnet* | `WEB-Subnet` | `10.4.1.0/24` | Spoke 01 | Tenant A |

## Virtual Machines

| Server Name | IP Address | Purpose | Environment | Tenant | Subnet |
| :--- | :--- | :--- | :--- | :--- | :--- |
| <img src="https://code.benco.io/icon-collection/logos/windows.svg" width="20" height="20" align="center" alt="Windows"> **DC01** | `192.168.1.4` | Domain Controller | On-Premises | Tenant A | `SharedServices` |
| <img src="https://code.benco.io/icon-collection/logos/windows.svg" width="20" height="20" align="center" alt="Windows"> **NPS01** | `192.168.1.5` | Network Policy Server (RADIUS) | On-Premises | Tenant A | `SharedServices` |
| <img src="https://code.benco.io/icon-collection/logos/windows.svg" width="20" height="20" align="center" alt="Windows"> **VPN01** | `192.168.1.6` | Routing and Remote Access server | On-Premises | Tenant A | `SharedServices` |
| <img src="https://code.benco.io/icon-collection/logos/linux-tux-colour.svg" width="20" height="20" align="center" alt="Linux"> **WEB01** | `192.168.2.4` | Web Server | On-Premises | Tenant A | `WEB-Subnet` |
| <img src="https://code.benco.io/icon-collection/logos/linux-tux-colour.svg" width="20" height="20" align="center" alt="Linux"> **WEB02** | `10.4.1.4` | Web Server | Spoke 01 | Tenant A | `WEB-Subnet` |

## Contents

**[Phase 1: Core Infrastructure & Base Connectivity](#phase-1-core-infrastructure--base-connectivity)**

- [Virtual WAN and virtual hub](#virtual-wan-and-virtual-hub)
- [User VPN configurations](#user-vpn-configurations)
- [Domain Controller: DC01](#domain-controller-dc01)
- [Network Policy Server (RADIUS): NPS01](#network-policy-server-radius-nps01)
- [Virtual Private Network (VPN) Server: VPN01](#virtual-private-network-vpn-server-vpn01)
- [Test connectivity: P2S client (certificate) to on-premises VPN01](#test-connectivity-p2s-client-certificate-to-on-premises-vpn01)

**[Phase 2: Spoke Integration, Routing & End-to-End Testing](#phase-2-spoke-integration-routing--end-to-end-testing)**

- [Configure the web servers (WEB01 and WEB02)](#configure-the-web-servers-web01-and-web02)
- [Connect a cross-tenant virtual network (spoke) to the Virtual WAN hub](#connect-a-cross-tenant-virtual-network-spoke-to-the-virtual-wan-hub)
- [User-defined routes (UDRs) for on-premises subnets](#user-defined-routes-udrs-for-on-premises-subnets)
- [Test connectivity: P2S client (IKEv2) to on-premises WEB01](#test-connectivity-p2s-client-ikev2-to-on-premises-web01)
- [Test connectivity: P2S client (OpenVPN) to spoke WEB02](#test-connectivity-p2s-client-openvpn-to-spoke-web02)

---

## Phase 1: Core Infrastructure & Base Connectivity

### Virtual WAN and virtual hub

The base Virtual WAN is deployed with Azure CLI. At this stage the hub has its gateways but nothing connected to them:

- Site-to-site (S2S): no VPN sites connected
- Point-to-site (P2S): no clients connected
- No virtual network connections

| Setting | Value |
|---|---|
| Resource group / region | AzureLab, UK South |
| Virtual WAN | VWAN, type Standard |
| Virtual hub | VWAN-Hub01, private address space 10.3.0.0/16 |
| S2S gateway | VPN-S2S-Gateway, 1 scale unit (500 Mbps × 2) |
| P2S gateway | VPN-P2S-Gateway, 1 scale unit (500 Mbps × 2, 500 clients) |
| P2S client address pool | 172.16.1.0/24 |
| Hub routing preference | VPN Gateway |

#### Virtual WAN

The Virtual WAN overview before the hub is added.

<img width="1920" alt="Azure portal: Virtual WAN VWAN overview, no hubs" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/deploy-01-vwan-overview.png" />

#### Virtual hub

VWAN-Hub01 with its VPN (Site to site) and User VPN (Point to site) gateways provisioned. No VPN sites are connected yet.

<img width="1870" alt="Azure portal: VWAN-Hub01 overview, User VPN configuration CBA-OVPN-Config" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/deploy-02-hub-overview.png" />

<img width="1870" alt="Azure portal: VWAN-Hub01 VPN (Site to site), OnPremises VPN site not connected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/deploy-03-hub-s2s.png" />

The **OnPremises** VPN site holds the on-premises details: the link IP address is VPN01's public IP, and the private address space is the on-premises VNet range.

<img width="1920" alt="Azure portal: VPN site OnPremises, private address space 192.168.0.0/16, link IP address, linked to VWAN-Hub01 and not connected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/deploy-03a-vpn-site-onpremises.png" />

<img width="1870" alt="Azure portal: VWAN-Hub01 User VPN (Point to site), CBA-OVPN-Config" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/deploy-04-hub-p2s.png" />

#### Default route table

All connections associate with and propagate to **defaultRouteTable**.

<img width="1870" alt="Azure portal: Edit route table, Associations, VWAN-Hub01/defaultRouteTable" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/deploy-05-route-table-associations.png" />

<img width="1870" alt="Azure portal: Edit route table, Propagations, VWAN-Hub01/defaultRouteTable" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/deploy-06-route-table-propagations.png" />



The P2S client address pool is **172.16.1.0/24**. The P2S gateway runs as two instances in an active-active pair for high availability, so Virtual WAN splits the pool into two /25 routes, one per instance. Each instance hands out its own client IPs and return traffic goes straight to the right instance:

| Route | Addresses |
|---|---|
| 172.16.1.0/25 | .0 – .127 |
| 172.16.1.128/25 | .128 – .255 |

Both routes appear in the effective routes of **defaultRouteTable**:

<img width="1870" alt="Azure portal: Effective routes for VWAN-Hub01/defaultRouteTable, 172.16.1.0/25 and 172.16.1.128/25" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/deploy-09-effective-routes.png" />

---

### User VPN configurations

A User VPN configuration holds the P2S server settings: tunnel type and how clients authenticate. Three are created, one per test. Each test page switches the hub's User VPN gateway to the configuration it needs.

| Configuration | Tunnel type | Authentication | NPS01 method | VPN client | Used in |
|---|---|---|---|---|---|
| CBA-OVPN-Config | OpenVPN | Azure certificate (P2SRootCert) | Not used (no RADIUS) | Azure VPN Client | [CBA](#test-connectivity-p2s-client-certificate-to-on-premises-vpn01) |
| RADIUS-IKEv2-Config | IKEv2 | RADIUS (NPS01) | EAP-MSCHAPv2 | Windows built-in VPN client | [Test-P2S-WEB01](#test-connectivity-p2s-client-ikev2-to-on-premises-web01) |
| RADIUS-OVPN-Config | OpenVPN | RADIUS (NPS01) | PAP | Azure VPN Client | [Test-P2S-WEB02](#test-connectivity-p2s-client-openvpn-to-spoke-web02) |

> [!NOTE]
> **Why three configurations rather than two:** RADIUS with IKEv2 uses EAP-MSCHAPv2, but RADIUS with OpenVPN only supports PAP, which is weaker: the user's password is sent to NPS, hidden only by the shared secret. A single combined IKEv2 + OpenVPN configuration would force PAP on the NPS server. Keeping them separate means PAP is only needed while RADIUS-OVPN-Config is in use.

#### User VPN configurations

**CBA-OVPN-Config** is the initial configuration, chosen to complete the P2S gateway setup.

<img width="1870" alt="Azure portal: User VPN configurations CBA-OVPN-Config associated with VWAN-Hub01, RADIUS-IKEv2-Config and RADIUS-OVPN-Config unassociated" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/deploy-07-user-vpn-configurations.png" />

#### Certificate-based authentication (CBA)

CBA-OVPN-Config uses **Azure certificate** authentication. The root certificate is named **P2SRootCert**, and its public certificate data is the Base64 text of the root certificate. Clients authenticate with a child certificate issued from this root (see [CBA](#test-connectivity-p2s-client-certificate-to-on-premises-vpn01)).

> [!NOTE]
> **Where the certificate data comes from:** [VWAN.ps1](scripts/Hybrid-Networking-with-Azure-Virtual-WAN/VWAN.ps1) runs `az network vpn-server-config create` with `--vpn-client-root-certs "…\P2SRootCert.cer"`. The CLI reads the DER-encoded file, converts it to Base64 and uploads it. Azure stores it as text, which is what the portal shows.

The **Azure certificate** tab of CBA-OVPN-Config:

<img width="1870" alt="Azure portal: User VPN configurations (CBA-OVPN-Config associated with VWAN-Hub01), Edit User VPN configuration, Azure certificate tab with root certificate P2SRootCert (certificate data blurred)" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/uvpn-03-create-user-vpn-azure-certificate.png" />

#### RADIUS authentication

There are two RADIUS configurations, one for Windows native VPN client and the other for Azure VPN Client. The gateway sends sign-in requests to NPS01 (**192.168.1.5**) on-premises over the S2S tunnel. The server secret must match the shared secret of the RADIUS client set up on NPS01 (see [NPS01](#network-policy-server-radius-nps01)).

The **RADIUS authentication** tab of RADIUS-IKEv2-Config:

<img width="1870" alt="Azure portal: Edit User VPN configuration, RADIUS authentication tab" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/uvpn-02-edit-user-vpn-radius.png" />

---

### Domain Controller: DC01

DC01 is the domain controller and DNS server for the `azurelab.local` lab domain. It hosts the user accounts and security group that a RADIUS server uses to authenticate point-to-site (P2S) VPN clients connecting through Azure Virtual WAN.

| Setting | Value |
|---|---|
| Operating system | Windows Server 2022 Datacenter |
| Hostname | DC01 |
| Static IP | 192.168.1.4 (set in Azure) |
| Default gateway | 192.168.1.1 |
| Domain (forest root) | azurelab.local |
| Azure virtual network | Vnet-OnPrem |
| Roles | Active Directory Domain Services, DNS Server |
| Account used to sign in | **azureadmin** (the local administrator) |

#### Install the AD DS and DNS roles

Starting point: DC01 is a standalone server in a workgroup with a static IP address.

<img width="1426" alt="Server Manager, Local Server: DC01 in a workgroup with static IP 192.168.1.4" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-01-server-manager-initial.png" />

In **Add Roles and Features**, select **Active Directory Domain Services** and **DNS Server**. AD DS needs DNS to locate domain controllers, so both roles are installed together.

1. Select **Active Directory Domain Services** and **DNS Server**.
2. Click **Next** on the AD DS information page.
3. Click **Next** on the DNS Server information page.
4. Install and wait for the installation to succeed. The server isn't a domain controller yet, so the wizard links to **Promote this server to a domain controller**.

<sub><i>Scroll sideways to see all four steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="640" alt="Add Roles and Features: Active Directory Domain Services and DNS Server selected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-02-roles-adds-dns-selected.png" />  <img width="640" alt="Add Roles and Features: Active Directory Domain Services information page" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-03-adds-role-info.png" />  <img width="640" alt="Add Roles and Features: DNS Server information page" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-04-dns-role-info.png" />  <img width="640" alt="Installation succeeded on DC01, with the option to promote the server to a domain controller" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-05-install-succeeded.png" />
</pre>

#### Promote DC01 to a domain controller

1. **Deployment Configuration:** add a new forest with the root domain `azurelab.local`. This is the first domain controller, so there is no existing domain to join.
2. **Domain Controller Options:** set the forest and domain functional level to Windows Server 2016, and keep **DNS server** and **Global Catalog** selected. The DSRM password is used for directory recovery.
3. **DNS Options:** the wizard warns that a DNS delegation can't be created. That's expected: there is no parent zone to delegate from, because `azurelab.local` is a private lab domain.
4. **Additional Options:** accept the NetBIOS name `AZURELAB`.
5. **Paths:** accept the default database, log and SYSVOL paths.
6. **Review Options:** review the selections.
7. **Prerequisites Check:** run the check, then select **Install**. The server restarts automatically when promotion finishes.

<sub><i>Scroll sideways to see all seven steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="640" alt="Deployment Configuration: add a new forest with root domain azurelab.local" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-06-deploy-new-forest.png" />  <img width="640" alt="Domain Controller Options: Windows Server 2016 functional level, DNS server and Global Catalog selected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-07-dc-options.png" />  <img width="640" alt="DNS Options: Create DNS delegation left unchecked" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-08-dns-options.png" />  <img width="640" alt="Additional Options: NetBIOS domain name AZURELAB" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-09-netbios-name.png" />  <img width="640" alt="Paths: default NTDS database, log and SYSVOL folders" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-10-paths.png" />  <img width="640" alt="Review Options: summary of the new forest configuration" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-11-review-options.png" />  <img width="640" alt="Prerequisites Check: all prerequisite checks passed" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-12-prereq-check.png" />
</pre>

After the restart, DC01 is a member of `azurelab.local`, and Server Manager shows the AD DS and DNS roles.

<img width="1426" alt="Server Manager after reboot: DC01 is a member of azurelab.local" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-13-server-manager-after-reboot.png" />

#### Configure DNS

##### Forward lookup zone

Promotion creates the `azurelab.local` zone automatically, including a **Host (A)** record for DC01.

<img width="890" alt="DNS Manager: dc01 Host (A) record 192.168.1.4 in azurelab.local" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-14-dns-forward-zone-a-record.png" />

##### Reverse lookup zone

No reverse lookup zones exist yet. A reverse zone lets IP addresses resolve back to names, which `nslookup` and other tools rely on when troubleshooting.

<img width="890" alt="DNS Manager: no reverse lookup zones configured" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-15-dns-no-reverse-zone.png" />

In the **New Zone Wizard**:

1. **Zone Type:** create a new **primary zone** stored in Active Directory, so the zone replicates with AD rather than through separate zone transfers.
2. **Active Directory Zone Replication Scope:** replicate the zone to all DNS servers running on domain controllers in `azurelab.local`.
3. **Reverse Lookup Zone Name:** choose an **IPv4** reverse lookup zone.
4. **Network ID:** enter the network ID of the Azure subnet DC01 sits in, `192.168.1`. The wizard turns this into the zone name `1.168.192.in-addr.arpa`.
5. **Dynamic Update:** allow only **secure dynamic updates**, so only authenticated domain members can register or change records.
6. **Completing the New Zone Wizard:** check the summary (`1.168.192.in-addr.arpa`, an Active Directory-integrated primary zone) and click **Finish**.

<sub><i>Scroll sideways to see all six steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="640" alt="New Zone Wizard: primary zone stored in Active Directory" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-16-new-zone-primary.png" />  <img width="640" alt="New Zone Wizard: replicate to all DNS servers on domain controllers in azurelab.local" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-17-new-zone-replication.png" />  <img width="640" alt="New Zone Wizard: IPv4 reverse lookup zone" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-18-new-zone-ipv4.png" />  <img width="640" alt="New Zone Wizard: network ID 192.168.1" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-19-new-zone-network-id.png" />  <img width="640" alt="New Zone Wizard: allow only secure dynamic updates" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-20-new-zone-dynamic-update.png" />  <img width="640" alt="New Zone Wizard complete: 1.168.192.in-addr.arpa, Active Directory-integrated primary" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-21-new-zone-complete.png" />
</pre>

##### PTR record for DC01

1. **Reverse lookup zone:** the new zone contains only its SOA and NS records. There is no PTR record for DC01 yet.
2. **DNS Manager:** in the `azurelab.local` forward lookup zone, open DC01's existing A record.
3. **DC01 Properties:** select **Update associated pointer (PTR) record** and apply. Windows creates the matching PTR record in the reverse zone.
4. **Reverse lookup zone:** the reverse zone now contains a PTR record mapping `192.168.1.4` to `dc01.azurelab.local`.

<sub><i>Scroll sideways to see all four steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="640" alt="DNS Manager: new reverse zone 1.168.192.in-addr.arpa with no PTR record yet" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-22-dns-reverse-zone-created.png" />  <img width="640" alt="DNS Manager: existing dc01 Host (A) record used to create the PTR record" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-23-dns-dc01-a-record.png" />  <img width="400" alt="dc01 Properties: Update associated pointer (PTR) record checked" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-24-dc01-update-ptr.png" />  <img width="640" alt="DNS Manager: PTR record 192.168.1.4 pointing to dc01.azurelab.local" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-25-dns-ptr-record.png" />
</pre>

#### Network configuration

##### Network adapter on DC01

DC01 uses its own IP address, `192.168.1.4`, as its preferred DNS server.

<img width="400" alt="IPv4 properties: static IP 192.168.1.4/24, gateway 192.168.1.1, preferred DNS 192.168.1.4" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-26-nic-ipv4-settings.png" />

> **Note:** **Static IP in Azure:** Microsoft recommends setting a VM's static private IP on the Azure network interface rather than inside the operating system. When it is also set in Windows, as here, it must match the address on the Azure NIC, otherwise connectivity to the VM can be lost.

##### Custom DNS on the Azure virtual network

In the Azure portal, set the DNS servers for **Vnet-OnPrem** to **Custom**, `192.168.1.4`. VMs on the network, including the RADIUS server, then use DC01 for DNS and can find the `azurelab.local` domain. VMs that are already running pick up the change after a restart, or once their DHCP lease renews.

<img width="1920" alt="Azure portal: Vnet-OnPrem DNS servers set to Custom, 192.168.1.4" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-27-azure-vnet-custom-dns.png" />

#### Users and security group

Initial state of **Active Directory Users and Computers**:

<img width="855" alt="Active Directory Users and Computers: initial state of azurelab.local" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-28-aduc-initial.png" />

Create an organisational unit (OU) named **AzureP2S** to hold the VPN accounts, so they can be managed separately from the default containers.

<img width="855" alt="Active Directory Users and Computers: new AzureP2S organisational unit" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-29-aduc-azurep2s-ou.png" />

Add the following accounts and group to the **AzureP2S** OU:

| Name | Type | Purpose |
|---|---|---|
| Admin User | User, member of *Domain Admins* | Used to join the RADIUS server to the domain |
| Azure-VPN-Group | Security group (global) | Controls which users the RADIUS server allows to connect to the Azure Virtual WAN P2S VPN |
| VPN User | User, member of *Azure-VPN-Group* | Test account for P2S VPN sign-in |

<img width="855" alt="Active Directory Users and Computers: Admin User, Azure-VPN-Group and VPN User in AzureP2S" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/dc01-30-aduc-users-and-group.png" />

> **Note:** For the purposes of this lab, **Admin User** has been granted **Domain Admins** membership.

---

### Network Policy Server (RADIUS): NPS01

NPS01 is the RADIUS server that authenticates point-to-site (P2S) VPN users connecting to the vWAN hub's User VPN gateway. Azure forwards each P2S sign-in to NPS01 through the site-to-site tunnel. NPS01 then checks the user against Active Directory and a network policy before allowing or denying the connection.

**Prerequisites**

- DC01 is built and the **azurelab.local** domain is available.
- The **Azure-VPN-Group** security group exists in Active Directory and contains the users who will connect over P2S.
- VWAN-Hub01 has a User VPN (point-to-site) gateway deployed.
- VPN01's site-to-site tunnel is connected (see [VPN01](#virtual-private-network-vpn-server-vpn01)). RADIUS traffic between Azure and NPS01 travels through it.

**Result:** NPS01 authenticates P2S VPN users who are members of Azure-VPN-Group, using EAP-MSCHAP v2.

| Setting | Value |
|---|---|
| Operating system | Windows Server 2022 Datacenter |
| Hostname | NPS01 |
| Static IP | 192.168.1.5 (set in Azure) |
| Default gateway | 192.168.1.1 |
| DNS server | 192.168.1.4 (DC01) |
| Domain | azurelab.local |
| Azure virtual network | Vnet-OnPrem, SharedServices subnet (192.168.1.0/24) |
| Roles | Network Policy and Access Services (NPS) |
| Account used to join the domain | **azurelab\azureadmin** |
| Account used to sign in | **azurelab\admin.user** (also used to register NPS) |

Initial state of NPS01 in **Server Manager**, joined to `azurelab.local`:

<img width="1426" alt="Server Manager, Local Server: NPS01 in domain azurelab.local" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-01-server-manager-domain.png" />

> [!NOTE]
> **Static IP set after deployment?**
> If NPS01's network interface was changed to a static IP in Azure after the VM was deployed, Windows keeps its old DHCP lease until it renews. Restarting the network adapters is a quick way to pick up the new address:
>
> ```powershell
> Get-NetAdapter | Restart-NetAdapter
> ```
>
> This briefly drops the network connection, so an RDP session disconnects and reconnects.

#### Install the Network Policy and Access Services role

1. Open **Add Roles and Features**. The starting state of the server roles is shown first.
2. Select **Network Policy and Access Services**.
3. Click **Next** on the Network Policy and Access Services information page.
4. Install and wait for the installation to succeed.

<sub><i>Scroll sideways to see all four steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="640" alt="Add Roles and Features: Select server roles, initial state" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-02-select-server-roles.png" />  <img width="640" alt="Add Roles and Features: Network Policy and Access Services selected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-03-roles-npas-selected.png" />  <img width="640" alt="Add Roles and Features: Network Policy and Access Services information page" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-04-npas-info.png" />  <img width="640" alt="Installation progress: installation succeeded on NPS01" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-05-installation-progress.png" />
</pre>

#### Register NPS in Active Directory

Registering NPS01 adds it to the **RAS and IAS Servers** group in Active Directory. NPS can then read users' dial-in properties when it authenticates them.

##### Make admin.user a local administrator

NPS is registered while signed in as **azurelab\admin.user**, so that account needs local administrator rights on NPS01. In **Computer Management > Local Users and Groups > Groups**, open **Administrators**.

<img width="954" alt="Computer Management: Local Users and Groups, Administrators group" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-06-local-groups-administrators.png" />

Add **AZURELAB\admin.user** as a member.

<img width="400" alt="Administrators Properties: AZURELAB\admin.user added as a member" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-07-administrators-add-admin-user.png" />

##### Register the server

Open the **Network Policy Server** console. Right-click **NPS (Local)** and select **Register server in Active Directory**.

<img width="1098" alt="NPS context menu: Register server in Active Directory" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-08-register-server-menu.png" />

<table>
<tr valign="top"><td>Click <b>OK</b> to authorise NPS01 to read users' dial-in properties from azurelab.local.</td><td>NPS01 is now authorised. Click <b>OK</b>.</td></tr>
<tr valign="top"><td><img width="382" alt="Network Policy Server: authorize this computer to read dial-in properties" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-09-register-confirm.png" /></td><td><img width="409" alt="Network Policy Server: computer is now authorized" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-10-register-success.png" /></td></tr>
</table>

#### Initial state of NPS

Before configuration there are no RADIUS clients, and only the two default network policies, which both deny access.

1. **RADIUS Clients:** none configured.
2. **Network Policies:** the two default policies only.

<sub><i>Scroll sideways to see both screenshots. Click either to open it at full size.</i></sub>

<pre>
<img width="900" alt="NPS console: RADIUS Clients, none configured" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-11-radius-clients-initial.png" />  <img width="900" alt="NPS console: Network Policies, default policies only" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-12-network-policies-initial.png" />
</pre>

#### Configure the Azure User VPN gateway for RADIUS

Azure assigns the RADIUS proxy IPs after RADIUS is enabled on the User VPN gateway. Those proxy IPs are the RADIUS clients added to NPS later.

The User VPN gateway starts with certificate authentication (**CBA-OVPN-Config**), and **RADIUS Proxy IPs** shows **None**.

<img width="1870" alt="Azure portal: VWAN-Hub01 User VPN (Point to site) before RADIUS" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-13-azure-p2s-gateway-initial.png" />

**RADIUS-OVPN-Config** already exists (see [UserVPNConfigurations](#user-vpn-configurations)); it uses RADIUS authentication with NPS01 (**192.168.1.5**) as the RADIUS server and the shared secret **azurelab**. Edit the User VPN gateway to select it:

- Set **Point to site server configuration** to **RADIUS-OVPN-Config**.
- Turn on **Use Remote/On-premises RADIUS server**.
- Click **Save**. Updating the hub can take 30 minutes or more.

<img width="1870" alt="Azure portal: Edit User VPN gateway with Use Remote/On-premises RADIUS server enabled" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-14-azure-p2s-enable-radius.png" />

After the update, **RADIUS Proxy IPs** shows the two proxy addresses Azure uses to talk to NPS01: **172.16.1.1** and **172.16.1.129**.

<img width="1870" alt="Azure portal: User VPN (Point to site) showing RADIUS Proxy IPs 172.16.1.1 and 172.16.1.129" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-15-azure-p2s-radius-proxy-ips.png" />

The hub's effective routes show the proxy subnets (**172.16.1.0/25** and **172.16.1.128/25**) and the on-premises range reached through the S2S gateway. NPS01's replies to the proxies go back through VPN01, which is why VPN01 has a static route for 172.16.1.0.

<img width="1870" alt="Azure portal: effective routes for VWAN-Hub01 defaultRouteTable" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-16-azure-effective-routes.png" />

#### Create the network policy

In the NPS console, right-click **Network Policies** and select **New**.

1. Name the policy **AzureP2S** and set **Type of network access server** to **Remote Access Server(VPN-Dial up)**.
2. Add a **User Groups** condition for **AZURELAB\Azure-VPN-Group**, so the policy only applies to members of that group.
3. Select **Access granted**.
4. Add **Microsoft: Secured password (EAP-MSCHAP v2)** as the EAP type. Untick all of the less secure authentication methods.
5. Configure Constraints: leave the defaults.
6. Configure Settings: leave the defaults.
7. Review the summary and click **Finish**. The new policy is placed above the two default **Deny Access** policies in the processing order, so it is evaluated first.

<sub><i>Scroll sideways to see all seven steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="682" alt="New Network Policy: policy name AzureP2S, type of network access server Remote Access Server(VPN-Dial up)" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-17-np-name.png" />  <img width="682" alt="New Network Policy: User Groups condition AZURELAB\Azure-VPN-Group" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-18-np-conditions.png" />  <img width="682" alt="New Network Policy: Access granted" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-19-np-access-granted.png" />  <img width="682" alt="New Network Policy: EAP-MSCHAP v2 authentication method" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-20-np-auth-methods.png" />  <img width="682" alt="New Network Policy: Configure Constraints, defaults" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-21-np-constraints.png" />  <img width="682" alt="New Network Policy: Configure Settings, defaults" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-22-np-settings.png" />  <img width="682" alt="Completing New Network Policy: AzureP2S summary" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-23-np-complete.png" />
</pre>

The **AzureP2S** policy appears under **Network Policies**.

<img width="1145" alt="NPS console: Network Policies listing AzureP2S first (processing order 1), Grant Access, source Remote Access Server(VPN-Dial up)" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-27-network-policies.png" />

#### Add the RADIUS clients

Add one RADIUS client for each Azure RADIUS proxy IP. Right-click **RADIUS Clients** and select **New**.

| Friendly name | Address |
|---|---|
| AzureP2S-Proxy01 | 172.16.1.1 |
| AzureP2S-Proxy02 | 172.16.1.129 |

For each client, select **Manual** and enter the same shared secret as in the Azure RADIUS server configuration (**azurelab**). The secret must match exactly on both sides.

<table>
<tr valign="top"><td><b>AzureP2S-Proxy01</b> (172.16.1.1)</td><td><b>AzureP2S-Proxy02</b> (172.16.1.129)</td></tr>
<tr valign="top"><td><img width="454" alt="New RADIUS Client: AzureP2S-Proxy01, address 172.16.1.1" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-24-radius-client-proxy01.png" /></td><td><img width="454" alt="New RADIUS Client: AzureP2S-Proxy02, address 172.16.1.129" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-25-radius-client-proxy02.png" /></td></tr>
</table>

Both clients now appear under RADIUS Clients.

<img width="945" alt="NPS console: RADIUS Clients AzureP2S-Proxy01 and AzureP2S-Proxy02" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/nps01-26-radius-clients-added.png" />

---

### Virtual Private Network (VPN) Server: VPN01

VPN01 is the on-premises end of the site-to-site (S2S) VPN to the Azure Virtual WAN (vWAN) hub. It runs Routing and Remote Access (RRAS) on Windows Server and uses an IKEv2 demand-dial interface to connect to the hub's VPN gateway. On-premises traffic for Azure is routed through it.

**Prerequisites**

- DC01 is built and the **azurelab.local** domain is available.
- The vWAN hub (VWAN-Hub01) has a site-to-site VPN gateway deployed.

**Result:** a connected S2S tunnel between VPN01 and VWAN-Hub01, with static routes that send Azure-bound traffic through it.

| Setting | Value |
|---|---|
| Operating system | Windows Server 2025 Datacenter |
| Hostname | VPN01 |
| Static IP | 192.168.1.6 (set in Azure) |
| Default gateway | 192.168.1.1 |
| DNS server | 192.168.1.4 (DC01) |
| Domain | azurelab.local |
| Azure virtual network | Vnet-OnPrem, SharedServices subnet (192.168.1.0/24) |
| Roles | Remote Access, using Routing and Remote Access (RRAS) for the S2S VPN |
| IP forwarding | Enabled on the Azure NIC and in RRAS |
| Account used to join the domain | **azurelab\azureadmin** |
| Account used to sign in | **azurelab\admin.user** |

> [!NOTE]
> **Why IP forwarding?**
> VPN01 routes traffic on behalf of other machines. Azure drops any traffic a NIC forwards unless IP forwarding is enabled on that NIC.
>
> After enabling it, restart the network adapters on VPN01 so that Windows picks up the change from Azure:
>
> ```powershell
> Get-NetAdapter | Restart-NetAdapter
> ```
>
> This briefly drops the network connection, so any RDP session will disconnect and reconnect.

Initial state of VPN01 in **Server Manager**, joined to `azurelab.local`:

<img width="1426" alt="Server Manager, Local Server: VPN01 in domain azurelab.local" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-01-server-manager-domain.png" />

#### Install the Remote Access role

Open **Add Roles and Features**:

1. **Server Roles:** the starting state of the server roles.
2. **Server Roles:** select **Remote Access**.
3. **Remote Access:** click **Next** on the information page.
4. **Role Services:** select the **DirectAccess and VPN (RAS)** and **Routing** role services.
5. **Add Features:** when **DirectAccess and VPN (RAS)** is selected, click **Add Features** to accept the required features.
6. **Web Server Role (IIS):** DirectAccess and VPN (RAS) depends on the Web Server (IIS) role, so the wizard adds it automatically.
7. **Role Services (IIS):** keep the default IIS role services.
8. **Installation progress:** install and wait for the installation to succeed.

<sub><i>Scroll sideways to see all eight steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="640" alt="Add Roles and Features: Select server roles, initial state" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-02-select-server-roles.png" />  <img width="640" alt="Add Roles and Features: Remote Access role selected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-03-roles-remote-access-selected.png" />  <img width="640" alt="Add Roles and Features: Remote Access information page" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-04-remote-access-info.png" />  <img width="640" alt="Remote Access role services: DirectAccess and VPN (RAS) and Routing selected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-06-role-services-ras-routing.png" />  <img width="435" alt="Add features required for DirectAccess and VPN (RAS)" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-05-add-required-features.png" />  <img width="640" alt="Add Roles and Features: Web Server Role (IIS) information page" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-07-web-server-iis-info.png" />  <img width="640" alt="Web Server (IIS) role services with default selections" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-08-iis-role-services.png" />  <img width="640" alt="Installation progress: installation succeeded on VPN01" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-09-installation-progress.png" />
</pre>

#### Configure Routing and Remote Access

In Server Manager, open **Tools > Routing and Remote Access**. The console automatically lists the local server, **VPN01 (local)**, which is not yet configured.

<img width="927" alt="Routing and Remote Access console before configuration" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-10-rras-console-initial.png" />



##### Allow Routing and Remote Access through the firewall

On VPN01, open **Windows Defender Firewall with Advanced Security** and add the predefined **Routing and Remote Access** inbound rules:

1. **Inbound Rules:** select **Inbound Rules**, then click **New Rule...** in the **Actions** pane.
2. **Rule Type:** select **Predefined** and choose **Routing and Remote Access**.
3. **Predefined Rules:** keep **L2TP-In**, **PPTP-In** and **GRE-In** ticked. They already exist, so the wizard updates them.
4. **Action:** select **Allow the connection** and click **Finish**.
5. **Result:** the three **Routing and Remote Access** rules are listed and enabled under **Inbound Rules**.

<sub><i>Scroll sideways to see all five steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="640" alt="Windows Defender Firewall with Advanced Security: Inbound Rules" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-fw-01-inbound-rules.png" />  <img width="640" alt="New Inbound Rule Wizard: Rule Type, Predefined Routing and Remote Access" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-fw-02-rule-type-predefined.png" />  <img width="640" alt="New Inbound Rule Wizard: Predefined Rules L2TP-In, PPTP-In and GRE-In ticked" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-fw-03-predefined-rules.png" />  <img width="640" alt="New Inbound Rule Wizard: Action, Allow the connection" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-fw-04-action-allow.png" />  <img width="640" alt="Inbound Rules: Routing and Remote Access rules enabled" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-fw-05-rras-rules-enabled.png" />
</pre>

Right-click **VPN01 (local)** and select **Configure and Enable Routing and Remote Access**.

<img width="925" alt="Context menu on VPN01: Configure and Enable Routing and Remote Access" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-11-configure-enable-rras.png" />

In the **Routing and Remote Access Server Setup Wizard**:

1. **Welcome:** click **Next**.
2. **Configuration:** select **Custom configuration**.
3. **Custom Configuration:** tick **Demand-dial connections (used for branch office routing)** and **LAN routing**.
4. **Completing the wizard:** click **Finish**, then start the service when prompted.

<sub><i>Scroll sideways to see all four steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="500" alt="Routing and Remote Access Server Setup Wizard welcome page" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-12-rras-setup-welcome.png" />  <img width="500" alt="Setup wizard: Custom configuration selected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-13-rras-custom-configuration.png" />  <img width="500" alt="Custom Configuration: Demand-dial connections and LAN routing selected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-14-rras-demand-dial-lan-routing.png" />  <img width="500" alt="Setup wizard complete: Demand-dial connections and LAN routing" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-15-rras-setup-complete.png" />
</pre>

##### Add the server by IP address

Creating the demand-dial interface under **VPN01 (local)** can fail with this error:

<img width="289" alt="Error: A phonebook entry cannot be added. The binding handle is invalid." src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-16-phonebook-error.png" />

To avoid it, add the server to the console by its IP address and do all further configuration under that entry. Right-click **Routing and Remote Access** and select **Add Server**.

<img width="1111" alt="Context menu on Routing and Remote Access: Add Server" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-17-add-server-menu.png" />

Select **The following computer** and enter **192.168.1.6**, VPN01's own IP address.

<img width="380" alt="Add Server: the following computer, 192.168.1.6" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-18-add-server-ip.png" />

Under **192.168.1.6**, the network interfaces and static routes start like this:

1. **Network Interfaces:** Loopback, Internal and Ethernet only.
2. **IPv4 > Static Routes:** no routes yet.

<sub><i>Scroll sideways to see both screenshots. Click either to open it at full size.</i></sub>

<pre>
<img width="935" alt="Network Interfaces: Loopback, Internal and Ethernet" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-19-network-interfaces-initial.png" />  <img width="959" alt="IPv4 Static Routes: no routes" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-20-static-routes-initial.png" />
</pre>

#### Create the demand-dial interface

The demand-dial interface needs the public IP address of the vWAN VPN gateway. In the Azure portal, go to **VWAN-Hub01 > VPN (Site to site)** and open the gateway. This lab uses the **VPN Gateway Instance 0** public IP.

<img width="1870" alt="Azure portal: Edit VPN Gateway showing the gateway instance public IP addresses, with the OnPremises VPN site behind" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-21-azure-vpn-gateway-public-ip.png" />

Under **192.168.1.6**, right-click **Network Interfaces** and select **New Demand-dial Interface**.

<img width="1112" alt="Context menu on Network Interfaces: New Demand-dial Interface" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-22-new-demand-dial-menu.png" />

In the **Demand-Dial Interface Wizard**:

1. **Welcome:** click **Next**.
2. **Interface Name:** name the interface **Azure-VWAN**.
3. **Connection Type:** select **Connect using virtual private networking (VPN)**.
4. **VPN Type:** select **IKEv2**.
5. **Destination Address:** enter the gateway's public IP address.
6. **Protocols and Security:** select **Route IP packets on this interface**.
7. **Dial-Out Credentials:** the wizard asks for dial-out credentials, but the connection uses a pre-shared key instead (configured next). This lab enters 192.168.1.6 as the user name. These credentials are not used to authenticate.
8. **Completing the wizard:** click **Finish**.

<sub><i>Scroll sideways to see all eight steps. Click any screenshot to open it at full size.</i></sub>

<pre>
<img width="499" alt="Demand-Dial Interface Wizard welcome page" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-23-dd-wizard-welcome.png" />  <img width="499" alt="Demand-Dial Interface Wizard: interface name Azure-VWAN" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-24-dd-interface-name.png" />  <img width="499" alt="Demand-Dial Interface Wizard: connect using virtual private networking (VPN)" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-25-dd-connection-type.png" />  <img width="499" alt="Demand-Dial Interface Wizard: VPN type IKEv2" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-26-dd-vpn-type.png" />  <img width="499" alt="Demand-Dial Interface Wizard: destination address 20.108.239.244" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-27-dd-destination-address.png" />  <img width="499" alt="Demand-Dial Interface Wizard: Route IP packets on this interface selected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-28-dd-protocols-security.png" />  <img width="499" alt="Demand-Dial Interface Wizard: dial-out credentials" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-29-dd-dial-out-credentials.png" />  <img width="499" alt="Demand-Dial Interface Wizard complete" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-30-dd-wizard-complete.png" />
</pre>

The **Azure-VWAN** interface now appears under Network Interfaces.

<img width="1113" alt="Network Interfaces: Azure-VWAN demand-dial interface added" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-31-demand-dial-interface-added.png" />

Check that forwarding is enabled: right-click **192.168.1.6**, select **Properties**, and on the **IPv4** tab confirm that **Enable IPv4 Forwarding** is ticked.

<img width="400" alt="192.168.1.6 Properties, IPv4 tab: Enable IPv4 Forwarding ticked" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-31a-ipv4-forwarding.png" />

##### Set the pre-shared key

Right-click **Azure-VWAN** and select **Properties**. On the **Security** tab, select **Use preshared key for authentication** and enter the key. This lab uses **azurelab**. The same key must be entered on the Azure connection later.

<img width="363" alt="Azure-VWAN Properties, Security tab: IKEv2 with preshared key authentication" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-32-azure-vwan-psk.png" />

##### Add static routes

Add static routes so that traffic for Azure goes through the tunnel. Under **192.168.1.6 > IPv4**, right-click **Static Routes** and select **New Static Route**. Add these three routes on the **Azure-VWAN** interface:

| Destination | Network mask | Metric | Purpose |
|---|---|---|---|
| 172.16.1.0 | 255.255.255.128 | 16 | P2S client address pool, first half (/25) |
| 172.16.1.128 | 255.255.255.128 | 15 | P2S client address pool, second half (/25) |
| 10.3.0.0 | 255.255.0.0 | 14 | Virtual Hub (Private Address Space) |

The two /25 routes match how the virtual hub splits the P2S pool between its two gateway instances. They are taken from the effective routes of the virtual hub's **defaultRouteTable**.

<img width="1113" alt="IPv4 Static Routes: 172.16.1.0, 172.16.1.128 and 10.3.0.0 via Azure-VWAN" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-32b-static-routes-configured.png" />

#### Set the pre-shared key in Azure and connect

The interface stays **Disconnected** until the pre-shared key is set on the Azure side and the connection is started from VPN01.

<img width="1113" alt="Network Interfaces: Azure-VWAN interface disconnected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-33-interface-disconnected.png" />

In the Azure portal, the **OnPremises** VPN site is already linked to **VWAN-Hub01** and shows **Not connected**. Only the pre-shared key needs to be supplied.

<img width="1870" alt="Azure portal: VPN site OnPremises not connected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-34-azure-vpn-site-not-connected.png" />

Edit the connection, enter the same pre-shared key as on VPN01 (**azurelab**) in **Pre-shared key (PSK)**, then click **Save**.

<img width="1870" alt="Azure portal: Edit VPN connection with pre-shared key" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-35-azure-vpn-connection-psk.png" />

The connection is started from VPN01, not Azure. On VPN01, right-click **Azure-VWAN** and select **Connect**.

#### Verify the connection

On VPN01, the **Azure-VWAN** interface shows **Connected**.

<img width="1113" alt="Network Interfaces: Azure-VWAN interface connected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-36-interface-connected.png" />

In the Azure portal, the **OnPremises** site shows **Connected**.

<img width="1870" alt="Azure portal: VPN site OnPremises connected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/vpn01-37-azure-vpn-site-connected.png" />

---

### Test connectivity: P2S client (certificate) to on-premises VPN01

Certificate-based authentication is the simplest way to test point-to-site (P2S) VPN connectivity to the vWAN hub. It needs no extra infrastructure, so it's used here first. RADIUS authentication against on-premises infrastructure is added later (see NPS01).

For this lab, a self-signed root certificate is created and uploaded to Azure. A child certificate signed by it is kept on each client that connects.

**Prerequisites**

- VWAN-Hub01 has a User VPN (point-to-site) gateway deployed.
- VPN01's site-to-site tunnel is connected (see [VPN01](#virtual-private-network-vpn-server-vpn01)).
- The P2S client is a Windows laptop with the Azure VPN Client installed.

**Result:** the laptop connects to VWAN-Hub01 over P2S and reaches VPN01 (192.168.1.6) on-premises through the hub. VPN01 is reached on its default IIS web page; IIS was installed alongside Routing and Remote Access.

#### Create the certificates

##### Root certificate

The root certificate is created in the current user's certificate store. Its public key is exported and uploaded to the vWAN User VPN configuration.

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

##### Child certificate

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

<img width="1156" alt="certmgr: P2SRootCert and P2SChildCert in Personal certificates" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-01-certmgr-p2s-certs.png" />

##### Export the root certificate

Export **P2SRootCert** without its private key, in **DER encoded binary X.509 (.CER)** format. This is the format the Azure CLI accepts for the vWAN User VPN configuration.

<table>
<tr valign="top"><td>Select <b>No, do not export the private key</b>.</td><td>Select <b>DER encoded binary X.509 (.CER)</b>.</td></tr>
<tr valign="top"><td><img width="535" alt="Certificate Export Wizard: do not export the private key" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-02-export-no-private-key.png" /></td><td><img width="535" alt="Certificate Export Wizard: DER encoded binary X.509 (.CER)" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-03-export-der-format.png" /></td></tr>
</table>

The resulting **P2SRootCert.cer** file is used by **[VWAN.ps1](scripts/Hybrid-Networking-with-Azure-Virtual-WAN/VWAN.ps1)** (in this repo) when it creates the User VPN configuration with the Azure CLI:

```powershell
az network vpn-server-config create `
  --resource-group $ResourceGroupVWAN `
  --name "CBA-OVPN-Config" `
  --protocols "OpenVPN" `
  --auth-types "Certificate" `
  --vpn-client-root-certs "C:\Users\Johnny\Downloads\P2SRootCert.cer"
```

#### Routing for P2S clients

##### Static routes on VPN01

VPN01 needs static routes on its **Azure-VWAN** S2S interface so that replies to P2S clients go back through the hub (see [VPN01](#add-static-routes)):

| Destination | Network mask | Metric | Purpose |
|---|---|---|---|
| 172.16.1.0 | 255.255.255.128 | 16 | P2S client address pool, first half (/25) |
| 172.16.1.128 | 255.255.255.128 | 15 | P2S client address pool, second half (/25) |
| 10.3.0.0 | 255.255.0.0 | 14 | Virtual Hub (Private Address Space) |

##### Hub effective routes

The hub's **defaultRouteTable** shows the on-premises side reached through the S2S gateway:

- $\color{#1EB446}{\textbf{172.16.1.0/25}}$ and $\color{#1EB446}{\textbf{172.16.1.128/25}}$: the P2S client address pool. Azure splits the /24 in half, one half per gateway instance.
- $\color{#1E82FF}{\textbf{192.168.0.0/16}}$: the on-premises network.

<img width="1870" alt="Azure portal: effective routes for VWAN-Hub01 defaultRouteTable" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-04-azure-effective-routes.png" />

#### Test from the laptop

##### Before connecting

The laptop's Wi-Fi adapter has IP address **192.168.0.117** on the home network. The output below is cut down to that adapter. The link-local address shows the adapter is interface **9** (`%9`).

<img width="979" alt="ipconfig /all, truncated to the Wireless LAN adapter WiFi" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-05-ipconfig-wifi.png" />

In the routing table, interface 9 is the Intel Wi-Fi adapter. Traffic for the home network (192.168.0.0/24) goes out through 192.168.0.117. No VPN routes exist yet.

<img width="819" alt="route print before any VPN connection" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-06-route-print-before-vpn.png" />

##### Configure the Azure VPN Client

Set the User VPN gateway's **Point to site server configuration** to **CBA-OVPN-Config**, which uses certificate authentication over OpenVPN, and click **Save**. The VPN client configuration package is downloaded from that configuration.

<img width="1870" alt="Azure portal: Edit User VPN gateway, point-to-site server configuration CBA-OVPN-Config" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-07a-azure-select-cba-ovpn.png" />

Select **Download virtual Hub User VPN profile**.

<img width="745" alt="Azure portal: User VPN (Point to site) with CBA-OVPN-Config, Download virtual Hub User VPN profile" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-07b-azure-download-profile.png" />

Open the Azure VPN Client and click **+** to add a profile.

<img width="1278" alt="Azure VPN Client: initial screen" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-08-azure-vpn-client-open.png" />

Open **azurevpnconfig.xml** from the downloaded VPN client configuration package (`C:\Users\Johnny\Downloads\vpnclientconfiguration\AzureVPN\azurevpnconfig.xml`) in a browser to view its contents. The highlighted entries are the ones the client uses.

<img width="1036" alt="azurevpnconfig.xml with the fields used by the Azure VPN Client highlighted" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-07-azurevpnconfig-xml.png" />

Fill in the client's fields using the values from the file. Two fields aren't in the file and are chosen from the dropdowns:

- **Server Validation > Certificate Information:** Microsoft's documentation gives two choices, **DigiCert Global Root G2** or **DigiCert Global Root CA**. This lab uses **DigiCert Global Root G2**.
- **Client Authentication > Certificate Information:** select **P2SChildCert**, the child certificate created earlier and stored in the Windows certificate store.

<img width="1278" alt="Azure VPN Client: connection fields populated with values from azurevpnconfig.xml" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-09-azure-vpn-client-filled.png" />

Click **Save**, then **Connect**.

<img width="1278" alt="Azure VPN Client: connection saved" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-10-azure-vpn-client-saved.png" />

##### Connected

Once connected, the client receives the VPN routes from the hub:

| VPN route | What it is |
|---|---|
| 10.3.0.0/16 | Virtual hub private address space |
| 172.16.1.128/25 | P2S client address pool (second half) |
| 192.168.0.0/16 | On-premises network, reached through the hub and VPN01's S2S tunnel |
| 172.16.1.0/25 | P2S client address pool (first half) |

<img width="1278" alt="Azure VPN Client: connected, showing VPN routes" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-11-azure-vpn-client-connected.png" />

##### Routing table after connecting

The laptop's P2S client IP address is **172.16.1.2**. The VPN adapter appears as interface **45** (VWAN_VWAN-Hub01), and the highlighted routes use 172.16.1.2 as their interface.

The home network route (192.168.0.0/24) is more specific than the VPN's 192.168.0.0/16, so home traffic stays on Wi-Fi. The rest of 192.168.0.0/16, including VPN01 at 192.168.1.6, goes through the VPN.

<img width="767" alt="route print after connecting, routes via 172.16.1.2 highlighted" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-12-route-print-connected.png" />

##### Learned routes on interface 45

`Get-NetRoute` filtered to interface 45 shows the same learned routes as `route print`, with less noise:

```powershell
Get-NetRoute -ifIndex 45
```

<img width="764" alt="Get-NetRoute -ifIndex 45" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-13-get-netroute-if45.png" />

#### Verify

VPN01 (192.168.1.6) runs IIS, so it can be reached over the P2S connection.

From the laptop, `curl.exe` returns the IIS start page:

<img width="1285" alt="curl.exe 192.168.1.6 returns the IIS start page" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-14-curl-vpn01.png" />

The IIS start page in a browser:

<img width="1121" alt="Browser: IIS Windows Server page on 192.168.1.6" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-15-iis-vpn01.png" />

---

## Phase 2: Spoke Integration, Routing & End-to-End Testing

### Configure the web servers (WEB01 and WEB02)

WEB01 and WEB02 are two nginx web servers on opposite sides of the vWAN: WEB01 is on-premises and WEB02 is in Spoke 01, a spoke in a different Azure tenant. Each one serves a customised default page that shows its own hostname in a different colour, so it's obvious which server answered a request when testing connectivity through the hub.

**Prerequisites**

- The WEB01 and WEB02 Linux VMs are deployed and reachable over SSH as **azureadmin**.

**Result:** both servers run nginx and serve a page that names the server: red on WEB01, blue on WEB02.

| Setting | WEB01 | WEB02 |
|---|---|---|
| Operating system | Ubuntu 22.04 | Ubuntu 22.04 |
| IP address | 192.168.2.4 | 10.4.1.4 |
| Environment | On-premises | Spoke 01 (different Azure tenant) |
| VNet / subnet | Vnet-OnPrem / WEB-Subnet (192.168.2.0/24) | Vnet-Spoke01 / WEB-Subnet (10.4.1.0/24) |
| Web server | nginx | nginx |
| Page colour | Red | Blue |

#### Install nginx

Run on **both** WEB01 and WEB02:

```bash
sudo apt update
sudo apt install -y nginx
```

#### Customise the default page

The command below overwrites nginx's default page. The heredoc is deliberately left unquoted (`<<EOF`, not `<<'EOF'`), so the shell replaces `$(hostname)` with the server's real name when the file is written.

On **WEB01** (red):

```bash
sudo tee /var/www/html/index.html > /dev/null <<EOF
<!DOCTYPE html>
<html>
<head>
<title>Welcome to nginx!</title>
<style>
    body {
        width: 35em;
        margin: 0 auto;
        font-family: Tahoma, Verdana, Arial, sans-serif;
    }
</style>
</head>
<body>
<h1>Welcome to nginx!</h1>
<p style="color: red;"> Hosted on $(hostname) </p>
<p>If you see this page, the nginx web server is successfully installed and
working. Further configuration is required.</p>

<p>For online documentation and support please refer to
<a href="http://nginx.org/">nginx.org</a>.<br/>
Commercial support is available at
<a href="http://nginx.com/">nginx.com</a>.</p>

<p><em>Thank you for using nginx.</em></p>
</body>
</html>
EOF
```

On **WEB02** (blue):

```bash
sudo tee /var/www/html/index.html > /dev/null <<EOF
<!DOCTYPE html>
<html>
<head>
<title>Welcome to nginx!</title>
<style>
    body {
        width: 35em;
        margin: 0 auto;
        font-family: Tahoma, Verdana, Arial, sans-serif;
    }
</style>
</head>
<body>
<h1>Welcome to nginx!</h1>
<p style="color: blue;"> Hosted on $(hostname) </p>
<p>If you see this page, the nginx web server is successfully installed and
working. Further configuration is required.</p>

<p>For online documentation and support please refer to
<a href="http://nginx.org/">nginx.org</a>.<br/>
Commercial support is available at
<a href="http://nginx.com/">nginx.com</a>.</p>

<p><em>Thank you for using nginx.</em></p>
</body>
</html>
EOF
```

---

### Connect a cross-tenant virtual network (spoke) to the Virtual WAN hub

This part of the lab connects a virtual network in a separate Azure tenant to the vWAN hub, so the laptop (over P2S) can reach WEB02 in that remote spoke.

**Prerequisites**

- VWAN-Hub01 is deployed in Tenant B.
- Vnet-Spoke01 (10.4.0.0/16) with WEB02 is deployed in Tenant A. Its address space must not overlap any other network connected to the hub.
- The Azure CLI is installed locally. Cross-tenant connections can't be made from the Azure portal or Cloud Shell.

**Result:** Vnet-Spoke01 is connected to VWAN-Hub01 and its 10.4.0.0/16 range appears in the hub's default route table.

| | Hub side | Spoke side |
|---|---|---|
| Tenant | Tenant B | Tenant A |
| Resource | VWAN-Hub01 (virtual hub) | Vnet-Spoke01 (virtual network) |
| Address space | 10.3.0.0/16 | 10.4.0.0/16 |
| Resource group | AzureLab | Spoke01 |
| Test VM | – | WEB02, 10.4.1.4 |

At the time of writing, a cross-tenant VNet connection can only be created with PowerShell or the Azure CLI, not the portal. This lab uses the Azure CLI.

#### Step 1: Prepare the peering user

One account, **Peering.User**, runs the commands. It's a native user in the hub's tenant and is invited as a guest into the spoke's tenant. In each tenant it's given the Azure RBAC role **Network Contributor** on the resource it needs to change.

The email addresses and UPNs below are for illustration only.

**Tenant A (spoke: Vnet-Spoke01 and WEB02)**

- **Owner:** `azurelab.spoke@outlook.com`
- **Peering.User:** guest (invited)
- **UPN:** `Peering.User_azurelabhuboutlook.onmicrosoft.com#EXT#@azurelabspokeoutlook.onmicrosoft.com`
- **Role:** Network Contributor on Vnet-Spoke01

**Tenant B (hub: VWAN-Hub01)**

- **Owner:** `azurelab.hub@outlook.com`
- **Peering.User:** native (created)
- **UPN:** `Peering.User@azurelabhuboutlook.onmicrosoft.com`
- **Role:** Network Contributor on VWAN-Hub01

#### Step 2: Sign in to both tenants

Sign in to each tenant as **Peering.User@azurelabhuboutlook.onmicrosoft.com**. The CLI keeps both sessions, so the next command can work across them.

```powershell
az login --tenant "########-####-####-####-#####tenantb"   # Tenant B (hub)
az login --tenant "########-####-####-####-#####tenanta"   # Tenant A (spoke)
```

#### Step 3: Select the hub's subscription

The connection is created on the hub, so set the hub's subscription as the current one:

```powershell
az account set --subscription "########-####-####-####-########subb"   # Tenant B (hub)
```

#### Step 4: Create the connection

The remote VNet can't be looked up across tenants, so its full resource ID is passed to `--remote-vnet`:

```powershell
$ResourceGroupVWAN = "AzureLab"
$VirtualHubName    = "VWAN-Hub01"

az network vhub connection create `
  --resource-group $ResourceGroupVWAN `
  --vhub-name $VirtualHubName `
  --name "RemoteSpokeConnection" `
  --remote-vnet "/subscriptions/########-####-####-####-########suba/resourceGroups/Spoke01/providers/Microsoft.Network/virtualNetworks/Vnet-Spoke01"
```

Vnet-Spoke01 now appears under the VWAN's **Virtual network connections**, connected through **RemoteSpokeConnection**.

<img width="1385" alt="Azure portal: VWAN virtual network connections, Vnet-Spoke01 connected via RemoteSpokeConnection" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/spoke-01-vnet-connection-connected.png" />

#### Check the routing

The lab uses the hub's **Default** route table for both association and propagation.

The connection's routing configuration shows it associated with, and propagating to, the **Default** route table.

<img width="1870" alt="Azure portal: Edit VNet Connection, associated with the Default route table" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/spoke-02-vnet-connection-routing.png" />

##### Hub effective routes

The hub's default route table now has one more route than in the certificate-based authentication (CBA) test:

| Prefix | What it is |
|---|---|
| $\color{#1EB446}{\textbf{172.16.1.0/25}}$, $\color{#1EB446}{\textbf{172.16.1.128/25}}$ | P2S client address pool |
| $\color{#1E82FF}{\textbf{192.168.0.0/16}}$ | On-premises network, via VPN01's S2S tunnel |
| $\color{#AA50FF}{\textbf{10.4.0.0/16}}$ | Vnet-Spoke01, a VNet in a separate Azure tenant  |

<img width="1870" alt="Azure portal: effective routes for VWAN-Hub01 defaultRouteTable including 10.4.0.0/16" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/spoke-03-effective-routes.png" />

The route table's **Associations** now include Vnet-Spoke01.

<img width="1172" alt="Azure portal: route table Associations including Vnet-Spoke01" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/spoke-04-route-table-associations.png" />

Its **Propagations** now include Vnet-Spoke01 too.

<img width="1172" alt="Azure portal: route table Propagations including Vnet-Spoke01" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/spoke-05-route-table-propagations.png" />

This spoke connection is tested later in the lab.

---

### User-defined routes (UDRs) for on-premises subnets

The on-premises environment is simulated in Azure by the virtual network Vnet-OnPrem, so its VMs (DC01, NPS01 and WEB01) use Azure's default routing, which doesn't know about the P2S clients. A user-defined route (UDR) sends the P2S client address space, **172.16.1.0/24**, to VPN01 (**192.168.1.6**) as a virtual appliance. VPN01 then forwards it over its S2S tunnel to the virtual hub.

**Prerequisites**

- VPN01's S2S tunnel is connected and IP forwarding is enabled on its NIC (see [VPN01](#virtual-private-network-vpn-server-vpn01)).

**Result:** DC01, NPS01 and WEB01 can reach P2S clients through VPN01.

#### Route table

The route table **rt-onprem-to-vwan** has one route, **To-VWAN-P2S**, sending 172.16.1.0/24 to the virtual appliance at 192.168.1.6 (VPN01).

<img width="1060" alt="Azure portal: route table rt-onprem-to-vwan, route To-VWAN-P2S 172.16.1.0/24 via VirtualAppliance 192.168.1.6" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/udr-01-routes.png" />

#### Associate the subnets

The route table is associated with **SharedServices** (DC01, NPS01 and VPN01) and **WEB-Subnet** (WEB01), so both subnets send P2S traffic through VPN01.

<img width="1060" alt="Azure portal: route table rt-onprem-to-vwan associated with SharedServices and WEB-Subnet" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/udr-02-subnets.png" />

#### How VPN01 forwards the traffic

The UDR only gets P2S traffic as far as VPN01. VPN01 then looks up its own static routes, which send the P2S pool and the virtual hub's address space over the **Azure-VWAN** S2S interface to the hub. The static routes are set up on [VPN01](#virtual-private-network-vpn-server-vpn01).

<img width="1113" alt="Routing and Remote Access: VPN01 static routes 172.16.1.0, 172.16.1.128 and 10.3.0.0 via Azure-VWAN" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/udr-03-static-routes.png" />

---

### Test connectivity: P2S client (IKEv2) to on-premises WEB01

This test connects the laptop to the vWAN hub with the **Windows built-in VPN client** over **IKEv2**, using the **RADIUS-IKEv2-Config** User VPN configuration. Sign-in is handled by the RADIUS server on-premises (NPS01). The test then reaches WEB01 on-premises.

**Prerequisites**

- NPS01 is set up as the RADIUS server (see [NPS01](#network-policy-server-radius-nps01)).
- VPN01's S2S tunnel and the on-premises UDR are in place (see [VPN01](#virtual-private-network-vpn-server-vpn01) and [UDR](#user-defined-routes-udrs-for-on-premises-subnets)).

**Result:** the laptop reaches WEB01 (192.168.2.4) over P2S, and WEB01 can reach the laptop.

| Test component | Details |
|---|---|
| VPN server configuration | RADIUS-IKEv2-Config |
| Client | Windows built-in VPN client (IKEv2) |
| User | vpn.user, domain azurelab.local |
| Laptop | Wi-Fi 192.168.0.117 (interface 9); P2S 172.16.1.130 (interface 45) |
| WEB01 | 192.168.2.4, Vnet-OnPrem (simulated on-premises) |
| NPS01 authentication method | EAP-MSCHAPv2 (set in the NPS01 network policy) |

#### Connect the laptop

##### Before connecting

The laptop's Wi-Fi adapter has IP address **192.168.0.117** on the home network. The output below is cut down to that adapter. The link-local address shows the adapter is interface **9** (`%9`).

<img width="979" alt="ipconfig /all, truncated to the Wireless LAN adapter WiFi" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-05-ipconfig-wifi.png" />

In the routing table, interface 9 is the Intel Wi-Fi adapter. Traffic for the home network (192.168.0.0/24) goes out through 192.168.0.117. No VPN routes exist yet.

<img width="819" alt="route print before any VPN connection" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-06-route-print-before-vpn.png" />

##### Switch the gateway to IKEv2

The gateway is still on **CBA-OVPN-Config** from the CBA test. Set its **Point to site server configuration** to **RADIUS-IKEv2-Config**.

<img width="1870" alt="Azure portal: Edit User VPN gateway, Point to site server configuration set to RADIUS-IKEv2-Config" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb-01-azure-select-radius-ikev2.png" />

Select **Download virtual Hub User VPN profile**.

<img width="745" alt="Azure portal: User VPN (Point to site) with RADIUS-IKEv2-Config, Download virtual Hub User VPN profile" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb-02-azure-download-profile.png" />

##### Install the VPN profile

Before installing, Windows has no VPN connections.

<img width="1640" alt="Windows Settings: VPN, no VPN connections" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb-03-windows-vpn-initial.png" />

Run **VpnClientSetupAmd64.exe** from the downloaded package's `WindowsAmd64` folder, e.g. `C:\Users\Johnny\Downloads\vpnclientconfiguration\WindowsAmd64\VpnClientSetupAmd64.exe`. The **VWAN_VWAN-Hub01** connection appears.

<img width="1640" alt="Windows Settings: VPN connection VWAN_VWAN-Hub01, not connected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb-04-windows-vpn-profile-installed.png" />

##### Connect

Sign in as **vpn.user** with domain **azurelab.local**.

<img width="344" alt="VWAN_VWAN-Hub01 sign-in window: vpn.user, azurelab.local" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb-06-vpn-auth-completed.png" />

The connection shows **Connected**.

<img width="1640" alt="Windows Settings: VPN connection VWAN_VWAN-Hub01, connected" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb-07-windows-vpn-connected.png" />

##### Check the routes

The VPN adapter is **interface 45** (VWAN_VWAN-Hub01, 172.16.1.130). 

The VPN adds routes for the virtual hub (10.3.0.0/16) and the P2S pool (172.16.1.0/24), but none for on-premises.

<img width="732" alt="route print after connecting: interfaces 9 and 45, VPN routes via 172.16.1.130" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb-08-route-print-connected.png" />

##### Add routes to on-premises

The Windows built-in IKEv2 client doesn't add routes from the gateway after it connects. It only uses the routes written into the profile when it was downloaded. The hub and P2S routes appear but the on-premises ones don't.

> [!NOTE]
> **Azure VPN Client:** in contrast, the Azure VPN Client receives the gateway's routes when it connects, so the Certificate Based Authentication test needed no static route.

Two routes are required to reach on-premises:

| Route | Subnet | Servers |
|---|---|---|
| 192.168.1.0/24 | SharedServices | DC01, NPS01, VPN01 |
| 192.168.2.0/24 | WEB-Subnet | WEB01 |

Run these commands to add them as persistent routes through the VPN interface (45):

```cmd
route -p add 192.168.1.0 mask 255.255.255.0 0.0.0.0 if 45
route -p add 192.168.2.0 mask 255.255.255.0 0.0.0.0 if 45
```
Resulting route table.

<img width="689" alt="route print after adding persistent routes to 192.168.1.0/24 and 192.168.2.0/24 via interface 45" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb-09-route-print-static-route.png" />

#### Test connectivity to WEB01

> [!NOTE]
> **ICMP:** ping and traceroute need ICMP allowed inbound on the target. A firewall rule was added for this.

**From WEB01 to the laptop:** the first hop is VPN01 (192.168.1.6), so the reply path to the P2S pool goes through VPN01's S2S tunnel.

<img width="960" alt="WEB01: traceroute and ping to 172.16.1.130 via 192.168.1.6" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb-10-web01-to-laptop.png" />

**From the laptop to WEB01:** `curl.exe` returns the page **Hosted on WEB01**.

<img width="1115" alt="Laptop: tracert and curl.exe to WEB01 192.168.2.4" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb-11-laptop-to-web01.png" />

The same page in a browser:

<img width="874" alt="Browser: nginx page Hosted on WEB01" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb-12-browser-web01.png" />

---

### Test connectivity: P2S client (OpenVPN) to spoke WEB02

This test connects the laptop to the vWAN hub with the **Azure VPN Client** over **OpenVPN**, using the **RADIUS-OVPN-Config** User VPN configuration. Sign-in is handled by the RADIUS server on-premises (NPS01). The test then reaches WEB02 in Spoke 01 (Vnet-Spoke01, 10.4.0.0/16), which is in a different Azure tenant. PAP is deliberately left disabled on NPS01, so the first connection fails; the failure is traced on NPS01 and fixed by enabling PAP.

**Prerequisites**

- NPS01 is set up as the RADIUS server (see [NPS01](#network-policy-server-radius-nps01)), reached over VPN01's S2S tunnel (see [VPN01](#virtual-private-network-vpn-server-vpn01)).
- WEB02 (10.4.1.4) is running in Vnet-Spoke01 (see [WEB-Servers](#configure-the-web-servers-web01-and-web02)), and Vnet-Spoke01 is connected to the hub across tenants (see [Spoke-CT](#connect-a-cross-tenant-virtual-network-spoke-to-the-virtual-wan-hub)).

**Result:** after PAP is enabled on NPS01's network policy, the laptop reaches WEB02 (10.4.1.4) over P2S, and WEB02 can reach the laptop.

| Test component | Details |
|---|---|
| VPN server configuration | RADIUS-OVPN-Config |
| Client | Azure VPN Client (OpenVPN) |
| User | vpn.user, domain azurelab.local |
| Laptop | Wi-Fi 192.168.0.117 (interface 9); P2S 172.16.1.2 (interface 45) |
| WEB02 | 10.4.1.4, Vnet-Spoke01 (different Azure tenant) |
| NPS01 authentication method | PAP (enabled during this test) |

#### Connect the laptop

##### Before connecting

The laptop's Wi-Fi adapter has IP address **192.168.0.117** on the home network. The output below is cut down to that adapter. The link-local address shows the adapter is interface **9** (`%9`).

<img width="979" alt="ipconfig /all, truncated to the Wireless LAN adapter WiFi" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-05-ipconfig-wifi.png" />

In the routing table, interface 9 is the Intel Wi-Fi adapter. Traffic for the home network (192.168.0.0/24) goes out through 192.168.0.117. No VPN routes exist yet.

<img width="819" alt="route print before any VPN connection" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/cba-06-route-print-before-vpn.png" />

##### Switch the gateway to OpenVPN

Set the User VPN gateway's **Point to site server configuration** to **RADIUS-OVPN-Config**.

<img width="1870" alt="Azure portal: Edit User VPN gateway, point-to-site server configuration RADIUS-OVPN-Config" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-01-azure-select-radius-ovpn.png" />

Select **Download virtual Hub User VPN profile**. The gateway now shows RADIUS-OVPN-Config.

<img width="745" alt="Azure portal: Download virtual Hub User VPN profile" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-02-azure-download-profile.png" />

##### Configure the Azure VPN Client

Open the Azure VPN Client and click **+** to add a profile.

<img width="1062" alt="Azure VPN Client: no connections, + highlighted" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-04-azure-vpn-client-open.png" />

Open **azurevpnconfig.xml** from the downloaded VPN client configuration package (`C:\Users\Johnny\Downloads\vpnclientconfiguration\AzureVPN\azurevpnconfig.xml`) in a browser to view its contents. The highlighted entries are the ones the client uses.

<img width="1036" alt="azurevpnconfig.xml with the fields used by the Azure VPN Client highlighted" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-05-azurevpnconfig-xml.png" />

Fill in the client's fields using the values from the file. The fields marked with yellow corner brackets aren't in the file:

- **Server Validation > Certificate Information:** Microsoft's documentation gives two choices, **DigiCert Global Root G2** or **DigiCert Global Root CA**. This lab uses **DigiCert Global Root G2**.
- **Username:** `azurelab.local\vpn.user`, plus its **Password**.

<img width="1062" alt="Azure VPN Client: connection filled in from azurevpnconfig.xml, username and password entered" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-06-azure-vpn-client-filled.png" />

Click **Save**, then **Connect**.

<img width="1062" alt="Azure VPN Client: connection saved" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-07-azure-vpn-client-saved.png" />

##### First connection fails

The connection fails. The client only reports **Server did not respond properly to VPN Control Packets**, which doesn't name the cause; the real reason is logged on NPS01.

<img width="1251" alt="Azure VPN Client: connection VWAN_VWAN-Hub01 failed" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-pap-01-client-failed.png" />

##### Troubleshoot on NPS01

On NPS01, open **Event Viewer > Custom Views > Server Roles > Network Policy and Access Services**. The failed sign-in is logged as event **6273** (Network Policy Server denied access to a user).

<img width="1557" alt="Event Viewer on NPS01: event 6273, Network Policy Server denied access to a user" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-pap-02-event-6273.png" />

The event details, with the two lines that explain the failure highlighted:

```diff
 Network Policy Server denied access to a user.

 Contact the Network Policy Server administrator for more information.

 User:
     Security ID:                     AZURELAB\vpn.user
     Account Name:                    azurelab\vpn.user
     Account Domain:                  AZURELAB
     Fully Qualified Account Name:    AZURELAB\vpn.user

 Client Machine:
     Security ID:                     NULL SID
     Account Name:                    -
     Fully Qualified Account Name:    -
     Called Station Identifier:       4.234.91.58
     Calling Station Identifier:      x.x.x.x

 NAS:
     NAS IPv4 Address:                172.16.1.1
     NAS IPv6 Address:                -
     NAS Identifier:                  azuregateway-0fe33907-57b9-3834-7d0b-17d4681ff453-8af4ddf0e19e.vpn.azure.com
     NAS Port-Type:                   Virtual
     NAS Port:                        -

 RADIUS Client:
     Client Friendly Name:            AzureP2S-Proxy01
     Client IP Address:               172.16.1.1

 Authentication Details:
     Connection Request Policy Name:  Use Windows authentication for all users
     Network Policy Name:             AzureP2S
     Authentication Provider:         Windows
     Authentication Server:           NPS01.azurelab.local
-    Authentication Type:             PAP
     EAP Type:                        -
     Account Session Identifier:      -
     Logging Results:                 Accounting information was written to the local log file.
     Reason Code:                     66
-    Reason:                          The user attempted to use an authentication method that is not enabled on the matching network policy.

```

With OpenVPN, the gateway can only send the sign-in to NPS using PAP (see [UserVPNConfigurations](#user-vpn-configurations)), but the network policy only allows EAP-MSCHAP v2.

##### Enable PAP on NPS01

Open the network policy **AzureP2S**, go to **Constraints > Authentication Methods**, tick **Unencrypted authentication (PAP, SPAP)** and click **OK**.

> [!NOTE]
> PAP is weaker than EAP-MSCHAP v2: the gateway sends the user's password to NPS, hidden only by the RADIUS shared secret. Here it's only needed while RADIUS-OVPN-Config is the hub's active configuration.

<img width="724" alt="AzureP2S network policy Constraints, Authentication Methods: Unencrypted authentication (PAP, SPAP) enabled" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-pap-04-policy-pap-on.png" />

##### Connected

After PAP is enabled, **Connect** is clicked again and the connection succeeds.

Once connected, the client receives the VPN routes from the hub. The on-premises and spoke routes are added automatically, so no static routes are needed.

> [!NOTE]
> **Windows built-in IKEv2 client:** in contrast, the built-in client only uses the routes written into the profile when it was downloaded, while the Azure VPN Client gets the gateway's routes each time it connects. The IKEv2 test needed static routes to reach on-premises.

| VPN route | What it is |
|---|---|
| 10.3.0.0/16 | Virtual hub private address space |
| 192.168.0.0/16 | On-premises network |
| 10.4.0.0/16 | Vnet-Spoke01 (WEB02), different Azure tenant |
| 172.16.1.128/25, 172.16.1.0/25 | P2S client address pool |

<img width="1251" alt="Azure VPN Client: connected, VPN IP address and VPN routes highlighted" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-08-azure-vpn-client-connected.png" />

##### Check the routes

The VPN adapter is **interface 45** (VWAN_VWAN-Hub01, 172.16.1.2).

The routing table shows the VPN routes for the virtual hub (10.3.0.0/16), the P2S pool (172.16.1.0/24), on-premises (192.168.0.0/16) and the spoke (10.4.0.0/16), all using 172.16.1.2 as their interface.

<img width="754" alt="route print after connecting: interface 45 and routes via 172.16.1.2 highlighted" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-09-route-print-connected.png" />

#### Test connectivity to WEB02

> [!NOTE]
> **ICMP:** ping and traceroute need ICMP allowed inbound on the target. A firewall rule was added for this.

**From WEB02 to the laptop:** traceroute reaches 172.16.1.2 in a single hop through the hub.

<img width="960" alt="WEB02: traceroute and ping to 172.16.1.2" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-10-web02-to-laptop.png" />

**From the laptop to WEB02:** `curl.exe` returns the page **Hosted on WEB02**.

<img width="1115" alt="Laptop: tracert and curl.exe to WEB02 10.4.1.4" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-11-laptop-to-web02.png" />

The same page in a browser:

<img width="874" alt="Browser: nginx page Hosted on WEB02" src="images/Hybrid-Networking-with-Azure-Virtual-WAN/p2sweb02-12-browser-web02.png" />

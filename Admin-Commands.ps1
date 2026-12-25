# Admin-Commands.ps1
# Reference of the one-off commands used in this lab, grouped by stage.
# Run each line on its own in an elevated PowerShell session on DC01. Not meant to run top to bottom.

$ou = "OU=HybridLab,DC=hybridlab,DC=local"

# --- Stage 2: verify the new domain ---
Get-ADDomain | Select-Object Name, DNSRoot, NetBIOSName
Resolve-DnsName _ldap._tcp.dc._msdcs.hybridlab.local -Type SRV
Test-NetConnection microsoft.com -Port 443
dcdiag /q
ipconfig /registerdns
Restart-Service Netlogon
dcdiag /test:ridmanager /q

# --- Stage 3: org checks ---
Get-ADUser -Filter * -SearchBase $ou | Format-Table Name, Enabled
Search-ADAccount -AccountDisabled -SearchBase $ou | Select-Object Name
whoami /groups | findstr /i "Domain Admins"   # "Group used for deny only" = session not elevated

# --- Stage 4: password policy and new-computer location ---
Get-ADDefaultDomainPasswordPolicy
redircmp "OU=Computers,OU=HybridLab,DC=hybridlab,DC=local"
# On CLIENT01: gpupdate /force, then gpresult /r /scope:user

# --- Stage 5: bulk changes (always rehearse with -WhatIf first) ---
Get-ADUser -Filter * -SearchBase "OU=Users,OU=HybridLab,DC=hybridlab,DC=local" | Set-ADUser -Company "HybridLab Inc" -WhatIf
Get-ADUser -Filter "Department -eq 'Sales' -and Enabled -eq 'True'" | Where-Object SamAccountName -ne "tmorgan" | Set-ADUser -Manager "tmorgan" -WhatIf

# Reports
New-Item -Path C:\Scripts\Reports -ItemType Directory
Get-ADUser -Filter * -SearchBase $ou -Properties Department, Title, Enabled, WhenCreated |
    Select-Object Name, SamAccountName, Department, Title, Enabled, WhenCreated |
    Export-Csv C:\Scripts\Reports\UserDirectory.csv -NoTypeInformation
Get-ADUser -Filter * -SearchBase $ou -Properties LastLogonDate |
    Where-Object { -not $_.LastLogonDate } | Select-Object Name, SamAccountName |
    Export-Csv C:\Scripts\Reports\NeverLoggedIn.csv -NoTypeInformation
Get-ADGroupMember "Domain Admins" | Select-Object Name, SamAccountName |
    Export-Csv C:\Scripts\Reports\DomainAdmins.csv -NoTypeInformation

# --- Stage 6: UPN suffix for cloud sign-in, AD Recycle Bin, sync ---
$suffix = "<tenant>.onmicrosoft.com"
Get-ADUser -Filter * -SearchBase "OU=Users,OU=HybridLab,DC=hybridlab,DC=local" |
    ForEach-Object { Set-ADUser $_ -UserPrincipalName "$($_.SamAccountName)@$suffix" -WhatIf }
Enable-ADOptionalFeature 'Recycle Bin Feature' -Scope ForestOrConfigurationSet -Target hybridlab.local
Get-ADSyncScheduler
Start-ADSyncSyncCycle -PolicyType Delta

# --- Stage 7: confirm a cloud password reset was written back to AD ---
Get-ADUser oreed -Properties PasswordLastSet | Select-Object Name, PasswordLastSet

# Create-BulkUsers.ps1
# Provisions users from a CSV into department OUs and security groups in hybridlab.local.
# CSV columns: FirstName, LastName, Username, Department, Title
# Run in an elevated PowerShell session on a domain controller (ActiveDirectory module).
# The initial password is asked for at run time and is never stored in this file or the CSV.

$users = Import-Csv C:\Scripts\newusers.csv
$pw = Read-Host "Enter initial password" -AsSecureString

foreach ($user in $users) {
    $ouPath = "OU=$($user.Department),OU=Users,OU=HybridLab,DC=hybridlab,DC=local"
    $group  = "SG-$($user.Department)"

    # Skip anyone who already exists, so the script is safe to re-run
    if (Get-ADUser -Filter "SamAccountName -eq '$($user.Username)'") {
        Write-Host "SKIPPED: $($user.Username) already exists" -ForegroundColor Yellow
        continue
    }

    $params = @{
        Name              = "$($user.FirstName) $($user.LastName)"
        GivenName         = $user.FirstName
        Surname           = $user.LastName
        SamAccountName    = $user.Username
        UserPrincipalName = "$($user.Username)@hybridlab.local"
        Path              = $ouPath
        Department        = $user.Department
        Title             = $user.Title
        AccountPassword   = $pw
        Enabled           = $true
    }

    try {
        New-ADUser @params -ErrorAction Stop
        Add-ADGroupMember -Identity $group -Members $user.Username -ErrorAction Stop
        Write-Host "CREATED: $($user.Username) in $($user.Department), added to $group" -ForegroundColor Green
    }
    catch {
        Write-Host "FAILED: $($user.Username) - $($_.Exception.Message)" -ForegroundColor Red
    }
}

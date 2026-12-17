param([string]$KeyDirectory = (Join-Path $env:LOCALAPPDATA 'CrossAmp/signing'))
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repo = [IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$directory = [IO.Path]::GetFullPath($KeyDirectory)
if ($directory.Equals($repo, [StringComparison]::OrdinalIgnoreCase) -or
    $directory.StartsWith($repo + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Keep the production signing key outside the repository and build artifacts.'
}
$key = Join-Path $directory 'release.p12'
$credential = Join-Path $directory 'release-password.clixml'
if ((Test-Path -LiteralPath $key) -or (Test-Path -LiteralPath $credential)) {
    throw 'Signing material already exists. It is never replaced automatically.'
}
$identity = [Security.Principal.WindowsIdentity]::GetCurrent().User
if (Test-Path -LiteralPath $directory) {
    $item = Get-Item -LiteralPath $directory
    if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        @(Get-ChildItem -LiteralPath $directory -Force).Count -ne 0 -or
        (Get-Acl -LiteralPath $directory).GetOwner([Security.Principal.SecurityIdentifier]) -ne $identity) {
        throw 'Use a new private directory or an empty directory owned by the current user. Existing unrelated data/ACLs are never changed.'
    }
}
$ancestor = [IO.DirectoryInfo]::new($directory).Parent
while ($null -ne $ancestor) {
    if ($ancestor.Exists -and ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Signing directory ancestors must not be junctions or symbolic links.'
    }
    $ancestor = $ancestor.Parent
}
New-Item -ItemType Directory -Force -Path $directory | Out-Null
$acl = [Security.AccessControl.DirectorySecurity]::new()
$acl.SetAccessRuleProtection($true, $false)
$acl.SetOwner($identity)
$inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
$rule = [Security.AccessControl.FileSystemAccessRule]::new($identity, 'FullControl', $inherit, 'None', 'Allow')
$acl.AddAccessRule($rule)
Set-Acl -LiteralPath $directory -AclObject $acl
$random = New-Object byte[] 32
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($random)
$password = [Convert]::ToBase64String($random)
$secure = ConvertTo-SecureString $password -AsPlainText -Force
$env:CROSSAMP_RELEASE_STORE_PASSWORD = $password
try {
    & keytool -genkeypair -storetype PKCS12 -keystore $key -alias crossamp-release `
        -keyalg RSA -keysize 4096 -validity 10950 -dname 'CN=CrossAmp Release Signing' `
        -storepass:env CROSSAMP_RELEASE_STORE_PASSWORD -noprompt
    if ($LASTEXITCODE -ne 0) { throw 'Key generation failed; inspect the private directory before retrying.' }
    [Management.Automation.PSCredential]::new('crossamp-release', $secure) |
        Export-Clixml -LiteralPath $credential
    Write-Output 'Private production key created. Password is Windows-user DPAPI protected. Complete the documented offline backup before publishing.'
} finally {
    Remove-Item Env:CROSSAMP_RELEASE_STORE_PASSWORD -ErrorAction SilentlyContinue
    $password = $null
    [Array]::Clear($random, 0, $random.Length)
}

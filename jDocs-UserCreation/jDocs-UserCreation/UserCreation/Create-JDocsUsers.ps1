<#
.SYNOPSIS
    jDocs User Creation Utility
    
.DESCRIPTION
    This script automates the creation of users in jDocs system by:
    1. Reading configuration from settings.json
    2. Authenticating with jDocs API
    3. Reading user data from users.json
    4. Creating users via API
    5. Logging results
    
.PARAMETER SettingsFile
    Path to settings.json configuration file
    
.PARAMETER UsersFile
    Path to users.json input file
    
.PARAMETER LogFile
    Path to log file (optional, defaults to logs\user-creation-YYYYMMDD-HHMMSS.log)
    
.EXAMPLE
    .\Create-JDocsUsers.ps1
    
.EXAMPLE
    .\Create-JDocsUsers.ps1 -SettingsFile "C:\jDocs\config\settings.json" -UsersFile "C:\jDocs\data\users.json"
    
.NOTES
    Author: jDocs Automation
    Version: 1.0
    Date: 2025-10-23
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory=$false)]
    [string]$SettingsFile = ".\settings.json",
    
    [Parameter(Mandatory=$false)]
    [string]$UsersFile = ".\users.json",
    
    [Parameter(Mandatory=$false)]
    [string]$LogFile = ""
)

#region Functions

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('INFO','SUCCESS','WARNING','ERROR')]
        [string]$Level = 'INFO'
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logMessage = "[$timestamp] [$Level] $Message"
    
    # Color coding for console
    switch ($Level) {
        'SUCCESS' { Write-Host $logMessage -ForegroundColor Green }
        'WARNING' { Write-Host $logMessage -ForegroundColor Yellow }
        'ERROR'   { Write-Host $logMessage -ForegroundColor Red }
        default   { Write-Host $logMessage -ForegroundColor White }
    }
    
    # Write to log file
    if ($script:LogFile) {
        Add-Content -Path $script:LogFile -Value $logMessage
    }
}

function Initialize-LogFile {
    if ([string]::IsNullOrEmpty($script:LogFile)) {
        $logDir = ".\logs"
        if (-not (Test-Path $logDir)) {
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        }
        $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
        $script:LogFile = Join-Path $logDir "user-creation-$timestamp.log"
    }
    
    Write-Log "==================================================" -Level INFO
    Write-Log "jDocs User Creation Utility Started" -Level INFO
    Write-Log "==================================================" -Level INFO
}

function Get-Configuration {
    param([string]$FilePath)
    
    Write-Log "Loading configuration from: $FilePath" -Level INFO
    
    if (-not (Test-Path $FilePath)) {
        Write-Log "Configuration file not found: $FilePath" -Level ERROR
        throw "Configuration file not found: $FilePath"
    }
    
    try {
        $config = Get-Content -Path $FilePath -Raw | ConvertFrom-Json
        Write-Log "Configuration loaded successfully" -Level SUCCESS
        return $config
    }
    catch {
        Write-Log "Failed to parse configuration file: $_" -Level ERROR
        throw
    }
}

function Get-UserData {
    param([string]$FilePath)
    
    Write-Log "Loading user data from: $FilePath" -Level INFO
    
    if (-not (Test-Path $FilePath)) {
        Write-Log "User data file not found: $FilePath" -Level ERROR
        throw "User data file not found: $FilePath"
    }
    
    try {
        $userData = Get-Content -Path $FilePath -Raw | ConvertFrom-Json
        $userCount = $userData.users.Count
        Write-Log "Loaded $userCount user(s) from input file" -Level SUCCESS
        return $userData.users
    }
    catch {
        Write-Log "Failed to parse user data file: $_" -Level ERROR
        throw
    }
}

function Get-JDocsAuthToken {
    param(
        [string]$BaseUrl,
        [string]$LoginEndpoint,
        [hashtable]$Credentials
    )
    
    Write-Log "Authenticating with jDocs API..." -Level INFO
    
    $loginUrl = "$BaseUrl$LoginEndpoint"
    
    try {
        # Prepare login body
        $body = @{
            username = $Credentials.username
            password = $Credentials.password
            grant_type = $Credentials.grant_type
        }
        
        # Make login request
        $response = Invoke-RestMethod -Uri $loginUrl -Method Post -Body $body -ContentType "application/x-www-form-urlencoded"
        
        if ($response.access_token) {
            Write-Log "Authentication successful" -Level SUCCESS
            return $response.access_token
        }
        else {
            Write-Log "Authentication failed: No access token returned" -Level ERROR
            throw "Authentication failed: No access token returned"
        }
    }
    catch {
        Write-Log "Authentication failed: $_" -Level ERROR
        Write-Log "Status Code: $($_.Exception.Response.StatusCode.value__)" -Level ERROR
        throw
    }
}

function New-JDocsUser {
    param(
        [string]$BaseUrl,
        [string]$CreateUserEndpoint,
        [string]$CallbackUrl,
        [string]$AccessToken,
        [PSCustomObject]$UserData
    )
    
    $createUserUrl = "$BaseUrl$CreateUserEndpoint"
    
    # Add callback URL parameter
    if ($CallbackUrl) {
        $createUserUrl += "?callbackUrl=$CallbackUrl"
    }
    
    try {
        # Prepare headers
        $headers = @{
            "Authorization" = "Bearer $AccessToken"
            "Content-Type" = "application/json"
        }
        
        # Convert user data to JSON
        $jsonBody = $UserData | ConvertTo-Json -Depth 10
        
        Write-Log "Creating user: $($UserData.UserName)" -Level INFO
        
        # Make create user request
        $response = Invoke-RestMethod -Uri $createUserUrl -Method Post -Headers $headers -Body $jsonBody
        
        Write-Log "User created successfully: $($UserData.UserName)" -Level SUCCESS
        return @{
            Success = $true
            UserName = $UserData.UserName
            Response = $response
        }
    }
    catch {
        $errorMessage = $_.Exception.Message
        if ($_.ErrorDetails.Message) {
            $errorMessage += " | Details: $($_.ErrorDetails.Message)"
        }
        
        Write-Log "Failed to create user $($UserData.UserName): $errorMessage" -Level ERROR
        
        return @{
            Success = $false
            UserName = $UserData.UserName
            Error = $errorMessage
        }
    }
}

#endregion

#region Main Script

try {
    # Initialize logging
    Initialize-LogFile
    
    # Load configuration
    $config = Get-Configuration -FilePath $SettingsFile
    
    # Load user data
    $users = Get-UserData -FilePath $UsersFile
    
    if ($users.Count -eq 0) {
        Write-Log "No users found in input file" -Level WARNING
        exit 0
    }
    
    # Authenticate
    $accessToken = Get-JDocsAuthToken `
        -BaseUrl $config.apiBaseUrl `
        -LoginEndpoint $config.loginEndpoint `
        -Credentials @{
            username = $config.credentials.username
            password = $config.credentials.password
            grant_type = $config.credentials.grant_type
        }
    
    # Create users
    Write-Log "==================================================" -Level INFO
    Write-Log "Starting user creation process" -Level INFO
    Write-Log "==================================================" -Level INFO
    
    $results = @{
        Total = $users.Count
        Success = 0
        Failed = 0
        Details = @()
    }
    
    foreach ($user in $users) {
        $result = New-JDocsUser `
            -BaseUrl $config.apiBaseUrl `
            -CreateUserEndpoint $config.createUserEndpoint `
            -CallbackUrl $config.callbackUrl `
            -AccessToken $accessToken `
            -UserData $user
        
        $results.Details += $result
        
        if ($result.Success) {
            $results.Success++
        }
        else {
            $results.Failed++
        }
        
        # Small delay to avoid rate limiting
        Start-Sleep -Milliseconds 500
    }
    
    # Summary
    Write-Log "==================================================" -Level INFO
    Write-Log "User Creation Summary" -Level INFO
    Write-Log "==================================================" -Level INFO
    Write-Log "Total Users: $($results.Total)" -Level INFO
    Write-Log "Successfully Created: $($results.Success)" -Level SUCCESS
    Write-Log "Failed: $($results.Failed)" -Level $(if ($results.Failed -gt 0) { 'ERROR' } else { 'INFO' })
    Write-Log "==================================================" -Level INFO
    
    # Export detailed results
    $resultsFile = $LogFile -replace '\.log$', '-results.json'
    $results | ConvertTo-Json -Depth 10 | Out-File -FilePath $resultsFile -Encoding UTF8
    Write-Log "Detailed results saved to: $resultsFile" -Level INFO
    
    # Exit with appropriate code
    if ($results.Failed -gt 0) {
        exit 1
    }
    else {
        exit 0
    }
}
catch {
    Write-Log "Critical error: $_" -Level ERROR
    Write-Log $_.ScriptStackTrace -Level ERROR
    exit 1
}
finally {
    Write-Log "Script execution completed" -Level INFO
}

#endregion

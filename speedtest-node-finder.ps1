#requires -Version 5.1
<#
.SYNOPSIS
Find Speedtest.net server IDs from an interactive terminal page or CLI query.

.EXAMPLE
.\speedtest-node-finder.ps1

.EXAMPLE
.\speedtest-node-finder.ps1 -Keyword Tokyo -Limit 20

.EXAMPLE
.\speedtest-node-finder.ps1 -Country JP -City Tokyo

.EXAMPLE
.\speedtest-node-finder.ps1 -Nearby -Limit 10
#>
[CmdletBinding()]
param(
    [Alias('q')]
    [string]$Keyword,

    [Alias('cc')]
    [string]$Country,

    [string]$City,

    [ValidateRange(0, 5000)]
    [int]$Limit = 100,

    [ValidateRange(5, 50)]
    [int]$PageSize = 15,

    [switch]$Interactive,

    [switch]$Nearby,

    [switch]$Refresh,

    [switch]$NoCache,

    [switch]$Csv,

    [switch]$Json
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Get-CachePath {
    $baseDir = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($baseDir)) {
        $baseDir = Join-Path -Path $PSScriptRoot -ChildPath '.cache'
    }

    $cacheDir = Join-Path -Path $baseDir -ChildPath 'SpeedtestNodeFinder'
    if (-not (Test-Path -LiteralPath $cacheDir)) {
        New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
    }

    Join-Path -Path $cacheDir -ChildPath 'nearby-servers.xml'
}

function Get-SpeedtestHeaders {
    @{
        'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36'
        'Accept' = 'application/json,text/plain,*/*'
        'Accept-Language' = 'zh-CN,zh;q=0.9,en;q=0.8'
        'Referer' = 'https://www.speedtest.net/'
        'Origin' = 'https://www.speedtest.net'
    }
}

function Get-AttrText {
    param(
        [Parameter(Mandatory = $true)]$Node,
        [Parameter(Mandatory = $true)][string]$Name
    )

    $attr = $Node.Attributes[$Name]
    if ($null -eq $attr) {
        return ''
    }

    return ([string]$attr.Value).Trim()
}

function Get-PropertyText {
    param(
        [Parameter(Mandatory = $true)]$Object,
        [Parameter(Mandatory = $true)][string]$Name
    )

    $prop = $Object.PSObject.Properties[$Name]
    if ($null -eq $prop -or $null -eq $prop.Value) {
        return ''
    }

    return ([string]$prop.Value).Trim()
}

function Test-ContainsText {
    param(
        [string]$Text,
        [string]$Needle
    )

    if ([string]::IsNullOrWhiteSpace($Needle)) {
        return $true
    }

    if ($null -eq $Text) {
        return $false
    }

    return $Text.IndexOf($Needle, [StringComparison]::CurrentCultureIgnoreCase) -ge 0
}

function New-ServerRecord {
    param(
        [Parameter(Mandatory = $true)][int]$ID,
        [string]$Sponsor,
        [string]$City,
        [string]$Country,
        [string]$CountryCode,
        [string]$HostName
    )

    $cc = ''
    if (-not [string]::IsNullOrWhiteSpace($CountryCode)) {
        $cc = $CountryCode.Trim().ToUpperInvariant()
    }

    $placeParts = @($City, $Country) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    $place = $placeParts -join ', '

    if (-not [string]::IsNullOrWhiteSpace($Sponsor) -and -not [string]::IsNullOrWhiteSpace($place)) {
        $displayName = "$Sponsor - $place"
    }
    elseif (-not [string]::IsNullOrWhiteSpace($Sponsor)) {
        $displayName = $Sponsor
    }
    elseif (-not [string]::IsNullOrWhiteSpace($place)) {
        $displayName = $place
    }
    else {
        $displayName = "Speedtest server $ID"
    }

    if (-not [string]::IsNullOrWhiteSpace($cc)) {
        $displayName = "$displayName ($cc)"
    }

    [pscustomobject]@{
        Node = $displayName
        ID = $ID
        Sponsor = $Sponsor
        City = $City
        Country = $Country
        CountryCode = $cc
        Host = $HostName
        Command = "speedtest -s $ID"
    }
}

function ConvertFrom-XmlServerNode {
    param([Parameter(Mandatory = $true)]$Node)

    $idText = Get-AttrText -Node $Node -Name 'id'
    $idValue = 0
    if (-not [int]::TryParse($idText, [ref]$idValue)) {
        return $null
    }

    New-ServerRecord `
        -ID $idValue `
        -Sponsor (Get-AttrText -Node $Node -Name 'sponsor') `
        -City (Get-AttrText -Node $Node -Name 'name') `
        -Country (Get-AttrText -Node $Node -Name 'country') `
        -CountryCode (Get-AttrText -Node $Node -Name 'cc') `
        -HostName (Get-AttrText -Node $Node -Name 'host')
}

function ConvertFrom-ApiServerObject {
    param([Parameter(Mandatory = $true)]$Server)

    $idText = Get-PropertyText -Object $Server -Name 'id'
    $idValue = 0
    if (-not [int]::TryParse($idText, [ref]$idValue)) {
        return $null
    }

    New-ServerRecord `
        -ID $idValue `
        -Sponsor (Get-PropertyText -Object $Server -Name 'sponsor') `
        -City (Get-PropertyText -Object $Server -Name 'name') `
        -Country (Get-PropertyText -Object $Server -Name 'country') `
        -CountryCode (Get-PropertyText -Object $Server -Name 'cc') `
        -HostName (Get-PropertyText -Object $Server -Name 'host')
}

function Get-XmlServerNodes {
    param([xml]$Document)

    @($Document.SelectNodes('//server[@id]'))
}

function Invoke-SpeedtestServerSearch {
    param(
        [string]$Search,
        [int]$RequestedLimit
    )

    $apiLimit = 100
    if ($RequestedLimit -eq 0) {
        $apiLimit = 1000
    }
    elseif ($RequestedLimit -gt $apiLimit) {
        $apiLimit = $RequestedLimit
    }

    $queryParts = @('engine=js', "limit=$apiLimit")
    if (-not [string]::IsNullOrWhiteSpace($Search)) {
        $queryParts += 'search=' + [Uri]::EscapeDataString($Search)
    }

    $uri = 'https://www.speedtest.net/api/js/servers?' + ($queryParts -join '&')

    $originalSecurityProtocol = [Net.ServicePointManager]::SecurityProtocol
    [Net.ServicePointManager]::SecurityProtocol = $originalSecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $response = Invoke-WebRequest -Uri $uri -Headers (Get-SpeedtestHeaders) -UseBasicParsing -TimeoutSec 30
    $servers = $response.Content | ConvertFrom-Json

    @(
        $servers |
            ForEach-Object { ConvertFrom-ApiServerObject -Server $_ } |
            Where-Object { $null -ne $_ } |
            Sort-Object CountryCode, City, Sponsor, ID
    )
}

function Invoke-SpeedtestNearbyDownload {
    $uris = @(
        'https://www.speedtest.net/speedtest-servers-static.php',
        'https://www.speedtest.net/speedtest-servers.php'
    )

    $headers = @{
        'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) SpeedtestNodeFinder/1.0'
        'Accept' = 'application/xml,text/xml,*/*'
    }

    $originalSecurityProtocol = [Net.ServicePointManager]::SecurityProtocol
    [Net.ServicePointManager]::SecurityProtocol = $originalSecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $lastError = $null
    foreach ($uri in $uris) {
        try {
            $response = Invoke-WebRequest -Uri $uri -Headers $headers -UseBasicParsing -TimeoutSec 30
            $content = [string]$response.Content
            [xml]$document = $content
            if ((Get-XmlServerNodes -Document $document).Count -gt 0) {
                return $content
            }
        }
        catch {
            $lastError = $_
        }
    }

    if ($null -ne $lastError) {
        throw "Could not download nearby Speedtest server list. Last error: $($lastError.Exception.Message)"
    }

    throw 'Could not download nearby Speedtest server list.'
}

function Get-SpeedtestNearbyXml {
    param(
        [switch]$Refresh,
        [switch]$NoCache
    )

    $cachePath = Get-CachePath
    $cacheExists = Test-Path -LiteralPath $cachePath
    $cacheIsFresh = $false

    if ($cacheExists) {
        $cacheAgeHours = ((Get-Date) - (Get-Item -LiteralPath $cachePath).LastWriteTime).TotalHours
        $cacheIsFresh = $cacheAgeHours -lt 24
    }

    if (-not $NoCache -and -not $Refresh -and $cacheIsFresh) {
        return Get-Content -LiteralPath $cachePath -Raw -Encoding UTF8
    }

    try {
        $content = Invoke-SpeedtestNearbyDownload
        if (-not $NoCache) {
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($cachePath, $content, $utf8NoBom)
        }
        return $content
    }
    catch {
        if (-not $NoCache -and $cacheExists) {
            Write-Warning "Download failed, using cached nearby list: $($_.Exception.Message)"
            return Get-Content -LiteralPath $cachePath -Raw -Encoding UTF8
        }

        throw
    }
}

function Get-SpeedtestNearbyRecords {
    param(
        [switch]$Refresh,
        [switch]$NoCache
    )

    $xmlContent = Get-SpeedtestNearbyXml -Refresh:$Refresh -NoCache:$NoCache
    [xml]$xmlDocument = $xmlContent

    @(
        Get-XmlServerNodes -Document $xmlDocument |
            ForEach-Object { ConvertFrom-XmlServerNode -Node $_ } |
            Where-Object { $null -ne $_ } |
            Sort-Object CountryCode, City, Sponsor, ID
    )
}

function Find-SpeedtestServers {
    param(
        [string]$Keyword,
        [string]$Country,
        [string]$City,
        [int]$RequestedLimit,
        [switch]$ForceNearby,
        [switch]$Refresh,
        [switch]$NoCache
    )

    $hasSearchFilter =
        (-not [string]::IsNullOrWhiteSpace($Keyword)) -or
        (-not [string]::IsNullOrWhiteSpace($Country)) -or
        (-not [string]::IsNullOrWhiteSpace($City))

    if ($ForceNearby -or -not $hasSearchFilter) {
        $records = Get-SpeedtestNearbyRecords -Refresh:$Refresh -NoCache:$NoCache
    }
    else {
        if (-not [string]::IsNullOrWhiteSpace($Keyword)) {
            $searchText = $Keyword
        }
        elseif (-not [string]::IsNullOrWhiteSpace($City)) {
            $searchText = $City
        }
        else {
            $searchText = $Country
        }

        $records = Invoke-SpeedtestServerSearch -Search $searchText -RequestedLimit $RequestedLimit
    }

    if (-not [string]::IsNullOrWhiteSpace($Keyword)) {
        $records = @(
            $records | Where-Object {
                (Test-ContainsText -Text $_.Node -Needle $Keyword) -or
                (Test-ContainsText -Text $_.Sponsor -Needle $Keyword) -or
                (Test-ContainsText -Text $_.City -Needle $Keyword) -or
                (Test-ContainsText -Text $_.Country -Needle $Keyword) -or
                (Test-ContainsText -Text $_.CountryCode -Needle $Keyword) -or
                (Test-ContainsText -Text $_.Host -Needle $Keyword)
            }
        )
    }

    if (-not [string]::IsNullOrWhiteSpace($Country)) {
        $records = @(
            $records | Where-Object {
                ($_.CountryCode -ieq $Country) -or
                (Test-ContainsText -Text $_.Country -Needle $Country)
            }
        )
    }

    if (-not [string]::IsNullOrWhiteSpace($City)) {
        $records = @($records | Where-Object { Test-ContainsText -Text $_.City -Needle $City })
    }

    $records = @($records | Sort-Object CountryCode, City, Sponsor, ID)

    if ($RequestedLimit -eq 0) {
        return $records
    }

    @($records | Select-Object -First $RequestedLimit)
}

function Shorten-Text {
    param(
        [string]$Text,
        [int]$MaxLength
    )

    if ($null -eq $Text) {
        return ''
    }

    if ($MaxLength -le 3) {
        return $Text.Substring(0, [Math]::Min($Text.Length, $MaxLength))
    }

    if ($Text.Length -le $MaxLength) {
        return $Text
    }

    return $Text.Substring(0, $MaxLength - 3) + '...'
}

function Write-Records {
    param(
        [array]$Records,
        [int]$OriginalCount,
        [int]$RequestedLimit
    )

    if ($Records.Count -eq 0) {
        Write-Error 'No matching Speedtest servers found.'
        return
    }

    foreach ($record in $Records) {
        "{0} | ID={1}" -f $record.Node, $record.ID
    }

    if ($RequestedLimit -ne 0 -and $OriginalCount -gt $Records.Count) {
        Write-Host ("Showing {0} of {1}. Use -Limit 0 to show all matches." -f $Records.Count, $OriginalCount)
    }
}

function Get-RecordByNumber {
    param(
        [array]$Records,
        [int]$Number
    )

    $index = $Number - 1
    if ($index -lt 0 -or $index -ge $Records.Count) {
        return $null
    }

    return $Records[$index]
}

function Set-ClipboardSafe {
    param([string]$Text)

    if (-not (Get-Command Set-Clipboard -ErrorAction SilentlyContinue)) {
        return $false
    }

    try {
        Set-Clipboard -Value $Text
        return $true
    }
    catch {
        return $false
    }
}

function Show-RecordDetail {
    param([Parameter(Mandatory = $true)]$Record)

    Clear-Host
    Write-Host 'Speedtest Node Finder' -ForegroundColor Cyan
    Write-Host '=====================' -ForegroundColor DarkCyan
    Write-Host ''
    Write-Host ("Node        : {0}" -f $Record.Node)
    Write-Host ("ID          : {0}" -f $Record.ID)
    Write-Host ("Sponsor     : {0}" -f $Record.Sponsor)
    Write-Host ("City        : {0}" -f $Record.City)
    Write-Host ("Country     : {0}" -f $Record.Country)
    Write-Host ("CountryCode : {0}" -f $Record.CountryCode)
    Write-Host ("Host        : {0}" -f $Record.Host)
    Write-Host ''
    Write-Host ("Command     : {0}" -f $Record.Command) -ForegroundColor Yellow
    Write-Host ''
    [void](Read-Host 'Press Enter to return')
}

function Invoke-SpeedtestRun {
    param([Parameter(Mandatory = $true)]$Record)

    Clear-Host
    Write-Host ("Running: {0}" -f $Record.Command) -ForegroundColor Yellow
    Write-Host ''

    if (-not (Get-Command speedtest -ErrorAction SilentlyContinue)) {
        Write-Host 'speedtest command was not found. Install Ookla Speedtest CLI, or copy the ID and test manually.' -ForegroundColor Red
        [void](Read-Host 'Press Enter to return')
        return
    }

    & speedtest -s $Record.ID
    Write-Host ''
    [void](Read-Host 'Speedtest finished. Press Enter to return')
}

function Update-InteractiveResults {
    param(
        [Parameter(Mandatory = $true)]$State,
        [switch]$ForceRefresh
    )

    try {
        $stateLimit = 1000
        $State.Records = @(
            Find-SpeedtestServers `
                -Keyword $State.Keyword `
                -Country $State.Country `
                -City $State.City `
                -RequestedLimit $stateLimit `
                -Refresh:($Refresh -or $ForceRefresh) `
                -NoCache:$NoCache
        )
        $State.Page = 0
        $State.Error = ''
        $State.Message = "Loaded $($State.Records.Count) nodes."
    }
    catch {
        $State.Records = @()
        $State.Page = 0
        $State.Error = $_.Exception.Message
        $State.Message = ''
    }
}

function Show-InteractivePage {
    param([Parameter(Mandatory = $true)]$State)

    Clear-Host
    $width = 100
    try {
        if ([Console]::WindowWidth -gt 0) {
            $width = [Console]::WindowWidth
        }
    }
    catch {
        $width = 100
    }

    $nameWidth = [Math]::Max(28, $width - 24)
    $format = "{0,4}  {1,-$nameWidth}  {2,8}"

    Write-Host 'Speedtest Node Finder' -ForegroundColor Cyan
    Write-Host '=====================' -ForegroundColor DarkCyan
    Write-Host ("Search: {0}    Country: {1}    City: {2}" -f $(if ([string]::IsNullOrWhiteSpace($State.Keyword)) { '-' } else { $State.Keyword }), $(if ([string]::IsNullOrWhiteSpace($State.Country)) { '-' } else { $State.Country }), $(if ([string]::IsNullOrWhiteSpace($State.City)) { '-' } else { $State.City }))
    Write-Host ''

    if (-not [string]::IsNullOrWhiteSpace($State.Error)) {
        Write-Host ("Error: {0}" -f $State.Error) -ForegroundColor Red
        Write-Host ''
    }
    elseif (-not [string]::IsNullOrWhiteSpace($State.Message)) {
        Write-Host $State.Message -ForegroundColor DarkGray
        Write-Host ''
    }

    if ($State.Records.Count -eq 0) {
        Write-Host 'No results. Type a keyword like Tokyo / Hong Kong / JP.' -ForegroundColor Yellow
    }
    else {
        $pageCount = [Math]::Ceiling($State.Records.Count / [double]$State.PageSize)
        if ($State.Page -lt 0) {
            $State.Page = 0
        }
        if ($State.Page -ge $pageCount) {
            $State.Page = [Math]::Max(0, $pageCount - 1)
        }

        $start = $State.Page * $State.PageSize
        $end = [Math]::Min($State.Records.Count - 1, $start + $State.PageSize - 1)

        Write-Host ($format -f 'No.', 'Node', 'ID') -ForegroundColor DarkGray
        Write-Host ($format -f '---', ('-' * [Math]::Min($nameWidth, 60)), '--------') -ForegroundColor DarkGray

        for ($i = $start; $i -le $end; $i++) {
            $record = $State.Records[$i]
            $rowNumber = $i + 1
            Write-Host ($format -f $rowNumber, (Shorten-Text -Text $record.Node -MaxLength $nameWidth), $record.ID)
        }

        Write-Host ''
        Write-Host ("Page {0}/{1}    Total {2}" -f ($State.Page + 1), $pageCount, $State.Records.Count) -ForegroundColor DarkGray
    }

    Write-Host ''
    Write-Host 'Commands: /keyword  s search  c country  t city  n next  p prev  number detail  copy number  run number  r refresh  clear  q quit' -ForegroundColor DarkGray
}

function Start-InteractiveUi {
    $state = [pscustomobject]@{
        Keyword = $Keyword
        Country = $Country
        City = $City
        Page = 0
        PageSize = $PageSize
        Records = @()
        Message = ''
        Error = ''
    }

    Update-InteractiveResults -State $state

    while ($true) {
        Show-InteractivePage -State $state
        $inputText = (Read-Host 'speedtest-node').Trim()

        if ([string]::IsNullOrWhiteSpace($inputText)) {
            continue
        }

        if ($inputText -match '^(q|quit|exit)$') {
            break
        }
        elseif ($inputText -match '^/(.+)$') {
            $state.Keyword = $Matches[1].Trim()
            Update-InteractiveResults -State $state
        }
        elseif ($inputText -match '^(s|search)$') {
            $state.Keyword = (Read-Host 'Keyword / node / city / sponsor').Trim()
            Update-InteractiveResults -State $state
        }
        elseif ($inputText -match '^(c|country)$') {
            $state.Country = (Read-Host 'Country or country code, e.g. JP / Japan / HK').Trim()
            Update-InteractiveResults -State $state
        }
        elseif ($inputText -match '^(t|city)$') {
            $state.City = (Read-Host 'City, e.g. Tokyo / Hong Kong').Trim()
            Update-InteractiveResults -State $state
        }
        elseif ($inputText -match '^(n|next)$') {
            $state.Page++
        }
        elseif ($inputText -match '^(p|prev|previous)$') {
            $state.Page--
        }
        elseif ($inputText -match '^(r|refresh)$') {
            Update-InteractiveResults -State $state -ForceRefresh
        }
        elseif ($inputText -match '^clear$') {
            $state.Keyword = ''
            $state.Country = ''
            $state.City = ''
            Update-InteractiveResults -State $state
        }
        elseif ($inputText -match '^copy\s+(\d+)$') {
            $record = Get-RecordByNumber -Records $state.Records -Number ([int]$Matches[1])
            if ($null -eq $record) {
                $state.Message = 'Number not found.'
                $state.Error = ''
            }
            elseif (Set-ClipboardSafe -Text $record.Command) {
                $state.Message = "Copied: $($record.Command)"
                $state.Error = ''
            }
            else {
                $state.Message = "Clipboard unavailable. Use manually: $($record.Command)"
                $state.Error = ''
            }
        }
        elseif ($inputText -match '^run\s+(\d+)$') {
            $record = Get-RecordByNumber -Records $state.Records -Number ([int]$Matches[1])
            if ($null -eq $record) {
                $state.Message = 'Number not found.'
                $state.Error = ''
            }
            else {
                Invoke-SpeedtestRun -Record $record
            }
        }
        elseif ($inputText -match '^\d+$') {
            $record = Get-RecordByNumber -Records $state.Records -Number ([int]$inputText)
            if ($null -eq $record) {
                $state.Message = 'Number not found.'
                $state.Error = ''
            }
            else {
                Show-RecordDetail -Record $record
            }
        }
        else {
            $state.Keyword = $inputText
            Update-InteractiveResults -State $state
        }
    }
}

$hasQuery =
    (-not [string]::IsNullOrWhiteSpace($Keyword)) -or
    (-not [string]::IsNullOrWhiteSpace($Country)) -or
    (-not [string]::IsNullOrWhiteSpace($City))

if ($Interactive -or (-not $hasQuery -and -not $Nearby -and -not $Csv -and -not $Json)) {
    Start-InteractiveUi
    exit 0
}

$allRecords = Find-SpeedtestServers `
    -Keyword $Keyword `
    -Country $Country `
    -City $City `
    -RequestedLimit 0 `
    -ForceNearby:$Nearby `
    -Refresh:$Refresh `
    -NoCache:$NoCache

if ($Limit -eq 0) {
    $selectedRecords = $allRecords
}
else {
    $selectedRecords = @($allRecords | Select-Object -First $Limit)
}

if ($Json) {
    $selectedRecords | ConvertTo-Json -Depth 3
    exit 0
}

if ($Csv) {
    $selectedRecords | ConvertTo-Csv -NoTypeInformation
    exit 0
}

Write-Records -Records $selectedRecords -OriginalCount $allRecords.Count -RequestedLimit $Limit

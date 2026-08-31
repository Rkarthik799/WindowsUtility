[CmdletBinding()]
param(
    [string]$EnginePath
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($EnginePath)) {
    $EnginePath = Join-Path $PSScriptRoot '..\windows_engine\bin\Release\net10.0\win-x64\publish\windows_engine.exe'
}
$enginePathResolved = [System.IO.Path]::GetFullPath($EnginePath)
$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$fixtureRoot = Join-Path $repoRoot '.acceptance-temp'
$results = [System.Collections.Generic.List[object]]::new()
$notifications = [System.Collections.Generic.List[object]]::new()
$nextId = 1
$engine = $null

function Add-Result {
    param([string]$Area, [string]$Test, [string]$Status, [string]$Evidence)
    $script:results.Add([pscustomobject]@{
        Area = $Area
        Test = $Test
        Status = $Status
        Evidence = $Evidence
    })
}

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Read-EngineMessage {
    param(
        [System.Diagnostics.Process]$Process,
        [datetime]$Deadline
    )

    $remaining = [int][math]::Max(1, ($Deadline - [datetime]::UtcNow).TotalMilliseconds)
    $read = $Process.StandardOutput.ReadLineAsync()
    if (-not $read.Wait($remaining)) {
        throw 'Timed out waiting for an engine message.'
    }
    $line = $read.Result
    if ($null -eq $line) {
        $stderr = $Process.StandardError.ReadToEnd()
        throw "Engine output ended unexpectedly. $stderr"
    }
    return $line | ConvertFrom-Json
}

function Wait-Notification {
    param(
        [System.Diagnostics.Process]$Process,
        [string]$Method,
        [string]$ScanId,
        [int]$TimeoutSeconds = 60
    )

    $deadline = [datetime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ([datetime]::UtcNow -lt $deadline) {
        $message = Read-EngineMessage -Process $Process -Deadline $deadline
        if ($message.method) {
            $script:notifications.Add($message)
            if ($message.method -eq $Method -and
                ([string]::IsNullOrEmpty($ScanId) -or $message.params.scanId -eq $ScanId)) {
                return $message
            }
        }
    }
    throw "Notification '$Method' did not arrive."
}

function Send-Request {
    param(
        [System.Diagnostics.Process]$Process,
        [string]$Method,
        [object]$Params = @{},
        [int]$TimeoutSeconds = 60
    )

    $id = $script:nextId++
    $payload = [ordered]@{
        jsonrpc = '2.0'
        id = $id
        method = $Method
        params = $Params
    } | ConvertTo-Json -Compress -Depth 12
    $Process.StandardInput.WriteLine($payload)
    $Process.StandardInput.Flush()

    $deadline = [datetime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ([datetime]::UtcNow -lt $deadline) {
        $message = Read-EngineMessage -Process $Process -Deadline $deadline
        if ($message.method) {
            $script:notifications.Add($message)
            continue
        }
        if ($message.id -eq $id) {
            if ($message.error) {
                throw "$Method failed [$($message.error.code)]: $($message.error.message) $($message.error.details)"
            }
            return $message.result
        }
    }
    throw "Request '$Method' did not complete."
}

function Start-TestEngine {
    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $script:enginePathResolved
    $startInfo.Arguments = "--parent-pid $PID"
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.CreateNoWindow = $true
    $startInfo.EnvironmentVariables['WINDOWS_UTILITY_DIAG_LOCKS'] = '1'
    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    [void]$process.Start()
    $ready = Wait-Notification -Process $process -Method 'engine.ready' -ScanId '' -TimeoutSeconds 5
    Assert-True ($ready.params.protocolVersion -eq '1.0') 'Unexpected engine-ready protocol.'
    return $process
}

function Stop-TestEngine {
    param([System.Diagnostics.Process]$Process)
    if ($null -eq $Process) { return }
    if (-not $Process.HasExited) {
        try { [void](Send-Request -Process $Process -Method 'engine.shutdown' -TimeoutSeconds 5) } catch {}
    }
    if (-not $Process.WaitForExit(5000)) { $Process.Kill() }
    $Process.Dispose()
}

if (-not (Test-Path -LiteralPath $enginePathResolved)) {
    throw "NativeAOT engine not found at $enginePathResolved"
}

if (Test-Path -LiteralPath $fixtureRoot) {
    $resolvedFixture = [System.IO.Path]::GetFullPath((Resolve-Path -LiteralPath $fixtureRoot).Path)
    if (-not $resolvedFixture.StartsWith($repoRoot + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to replace fixture outside repository: $resolvedFixture"
    }
    Remove-Item -LiteralPath $resolvedFixture -Recurse -Force
}
New-Item -ItemType Directory -Path $fixtureRoot | Out-Null

try {
    $branch = $fixtureRoot
    1..6 | ForEach-Object {
        $branch = Join-Path $branch "level-$_"
        New-Item -ItemType Directory -Path $branch | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $branch "depth-$_.txt"), ('depth-data-' * 64))
    }
    1..12 | ForEach-Object {
        [System.IO.File]::WriteAllText((Join-Path $fixtureRoot "root-file-$_.bin"), ('allocation-test-' * 128))
    }

    $engine = Start-TestEngine
    $hello = Send-Request -Process $engine -Method 'protocol.hello' -TimeoutSeconds 5
    $ping = Send-Request -Process $engine -Method 'ping' -TimeoutSeconds 5
    Assert-True ($hello.protocolVersion -eq '1.0') 'Protocol hello was not version 1.0.'
    Assert-True ($hello.capabilities.Count -ge 13) 'Expected foundation capabilities were missing.'
    Assert-True ($ping.message -eq 'pong') 'Ping did not return pong.'
    Add-Result 'T1' 'NativeAOT stdio handshake' 'PASS' "protocol=$($hello.protocolVersion), capabilities=$($hello.capabilities.Count), pid=$($hello.engine.pid)"

    $scanStart = Send-Request -Process $engine -Method 'scan.start' -Params @{ rootPath = $fixtureRoot } -TimeoutSeconds 5
    $scanComplete = Wait-Notification -Process $engine -Method 'scan.completed' -ScanId $scanStart.scanId -TimeoutSeconds 30
    $progressCount = @($notifications | Where-Object { $_.method -eq 'scan.progress' -and $_.params.scanId -eq $scanStart.scanId }).Count
    $streamedNodeIds = @($notifications |
        Where-Object { $_.method -eq 'scan.node.updated' -and $_.params.scanId -eq $scanStart.scanId } |
        ForEach-Object { $_.params.node.id } |
        Sort-Object -Unique)
    Assert-True ($progressCount -gt 0) 'No progressive scan notifications were emitted.'
    Assert-True ($streamedNodeIds.Count -le 1) 'The engine streamed unrequested directory nodes across IPC.'
    Assert-True ($scanComplete.params.fileCount -ge 18) 'Fixture scan file count was incomplete.'

    $rootPage = Send-Request -Process $engine -Method 'scan.children' -Params @{ scanId = $scanStart.scanId; nodeId = $scanStart.rootNode.id; offset = 0; limit = 2 }
    Assert-True ($rootPage.children.Count -le 2) 'scan.children exceeded its requested page size.'
    Assert-True ($rootPage.hasMore -eq $true) 'Bounded root page did not report remaining children.'
    $allRoot = Send-Request -Process $engine -Method 'scan.children' -Params @{ scanId = $scanStart.scanId; nodeId = $scanStart.rootNode.id; offset = 0; limit = 200 }
    $current = @($allRoot.children | Where-Object { $_.name -eq 'level-1' })[0]
    Assert-True ($null -ne $current) 'First drill-down folder was missing.'
    2..6 | ForEach-Object {
        $level = $_
        $page = Send-Request -Process $engine -Method 'scan.children' -Params @{ scanId = $scanStart.scanId; nodeId = $current.id; offset = 0; limit = 200 }
        $current = @($page.children | Where-Object { $_.name -eq "level-$level" })[0]
        $availableNames = @($page.children | ForEach-Object { $_.name }) -join ', '
        Assert-True ($null -ne $current) "Drill-down failed at level $level. Available children: $availableNames"
    }
    Add-Result 'T2' 'Progress, bounded IPC, paging, and six-level drill-down' 'PASS' "files=$($scanComplete.params.fileCount), bytes=$($scanComplete.params.totalBytes), progressEvents=$progressCount, streamedNodeIds=$($streamedNodeIds.Count)"

    $cancelStart = Send-Request -Process $engine -Method 'scan.start' -Params @{ rootPath = 'C:\' } -TimeoutSeconds 5
    $cancel = Send-Request -Process $engine -Method 'scan.cancel' -Params @{ scanId = $cancelStart.scanId } -TimeoutSeconds 10
    Assert-True ($cancel.accepted -eq $true) 'Engine did not accept scan cancellation.'
    $cancelled = Wait-Notification -Process $engine -Method 'scan.failed' -ScanId $cancelStart.scanId -TimeoutSeconds 30
    Assert-True ($cancelled.params.details -match 'cancel') 'Cancellation did not stop engine work.'
    Add-Result 'T2' 'Cancellation stops active enumeration' 'PASS' $cancelled.params.details

    $inventory = Send-Request -Process $engine -Method 'packages.list' -TimeoutSeconds 120
    $invalidScopes = @($inventory.packages | Where-Object { $_.scope -notin @('perUser', 'provisioned', 'both') })
    Assert-True ($invalidScopes.Count -eq 0) 'Inventory returned an invalid package scope.'
    Add-Result 'T3' 'Unelevated package inventory and scopes' 'PASS' "packages=$($inventory.packages.Count), currentUser=$($inventory.currentUserPackageCount), provisioned=$($inventory.provisionedPackageCount), source=$($inventory.provisionedSource), available=$($inventory.provisionedAvailable)"

    $rejected = Send-Request -Process $engine -Method 'packages.remove' -Params @{ packageKey = 'Microsoft.WindowsCalculator' } -TimeoutSeconds 10
    Assert-True ($rejected.failureCode -eq 'TARGET_NOT_ALLOWED') 'Removal allowlist did not reject an unsupported package.'
    Assert-True ($rejected.removalStarted -ne $true) 'Unsupported removal unexpectedly started.'
    Add-Result 'T4' 'Non-target safety allowlist' 'PASS' "failureCode=$($rejected.failureCode), removalStarted=$($rejected.removalStarted)"

    $lockedPath = Join-Path $fixtureRoot 'locked-test.txt'
    [System.IO.File]::WriteAllText($lockedPath, 'disposable locked acceptance data')
    $lock = [System.IO.File]::Open($lockedPath, 'Open', 'ReadWrite', 'None')
    try {
        $lockedReview = Send-Request -Process $engine -Method 'secureDelete.inspect' -Params @{ paths = @($lockedPath) } -TimeoutSeconds 30
        Assert-True ($lockedReview.canDelete -eq $false) 'Locked selection was incorrectly deletable.'
        Assert-True ($lockedReview.files[0].state -eq 'locked') "Locked file was not identified as locked. state=$($lockedReview.files[0].state), message=$($lockedReview.files[0].message)"
        Assert-True ($lockedReview.files[0].lockingProcesses.Count -gt 0) 'Holding process name/PID was not reported.'
        Add-Result 'T6' 'Locked-file process reporting' 'PASS' "holder=$($lockedReview.files[0].lockingProcesses[0].displayName), pid=$($lockedReview.files[0].lockingProcesses[0].pid)"
    } finally {
        $lock.Dispose()
    }

    $deletePath = Join-Path $fixtureRoot 'shred-test.txt'
    [System.IO.File]::WriteAllText($deletePath, ('sensitive-disposable-data-' * 4096))
    Set-Content -LiteralPath $deletePath -Stream 'private-stream' -Value 'named stream secret' -NoNewline
    $deleteReview = Send-Request -Process $engine -Method 'secureDelete.inspect' -Params @{ paths = @($deletePath) } -TimeoutSeconds 30
    Assert-True ($deleteReview.canDelete -eq $true) 'Disposable file did not pass review.'
    $wrongConfirmation = Send-Request -Process $engine -Method 'secureDelete.start' -Params @{ selectionId = $deleteReview.selectionId; confirmation = 'shred' } -TimeoutSeconds 10
    Assert-True ($wrongConfirmation.started -eq $false) 'Incorrect confirmation unexpectedly started deletion.'
    Assert-True (Test-Path -LiteralPath $deletePath) 'Incorrect confirmation altered the file.'
    $deleteReview = Send-Request -Process $engine -Method 'secureDelete.inspect' -Params @{ paths = @($deletePath) } -TimeoutSeconds 30
    $deleted = Send-Request -Process $engine -Method 'secureDelete.start' -Params @{ selectionId = $deleteReview.selectionId; confirmation = 'SHRED' } -TimeoutSeconds 120
    Assert-True ($deleted.succeeded -eq $true) 'Secure delete did not succeed.'
    Assert-True (-not (Test-Path -LiteralPath $deletePath)) 'Securely deleted file still exists.'
    Assert-True ($deleted.files[0].passesCompleted -eq 3) 'Secure delete did not complete three passes.'
    Add-Result 'T6' 'Confirmation gate, named stream, three-pass delete' 'PASS' "passes=$($deleted.files[0].passesCompleted), bytes=$($deleted.bytesOverwritten)"

    Stop-TestEngine -Process $engine
    $engine = $null
    Add-Result 'T7' 'Graceful child shutdown' 'PASS' 'engine.shutdown returned and process exited'

    $orphanInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $orphanInfo.FileName = $enginePathResolved
    $orphanInfo.Arguments = '--parent-pid 2147483647'
    $orphanInfo.UseShellExecute = $false
    $orphanInfo.CreateNoWindow = $true
    $orphan = [System.Diagnostics.Process]::Start($orphanInfo)
    $exited = $orphan.WaitForExit(5000)
    if (-not $exited) { $orphan.Kill() }
    Assert-True $exited 'Engine did not exit after detecting a missing parent.'
    Add-Result 'T7' 'Missing-parent orphan prevention' 'PASS' "exitCode=$($orphan.ExitCode)"
    $orphan.Dispose()
} finally {
    Stop-TestEngine -Process $engine
    if (Test-Path -LiteralPath $fixtureRoot) {
        $resolvedFixture = [System.IO.Path]::GetFullPath((Resolve-Path -LiteralPath $fixtureRoot).Path)
        if ($resolvedFixture.StartsWith($repoRoot + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) {
            Remove-Item -LiteralPath $resolvedFixture -Recurse -Force
        }
    }
}

$results | Format-Table -AutoSize -Wrap
$failed = @($results | Where-Object Status -ne 'PASS')
if ($failed.Count -gt 0) { exit 1 }

# Run in Windows PowerShell 5.1 with a dedicated, licensed CATIA V5 session.
param([Parameter(Mandatory=$true)][string]$Folder)
$ErrorActionPreference = 'Stop'
$root = (Get-Item -LiteralPath $Folder).FullName
$catia = [Runtime.InteropServices.Marshal]::GetActiveObject('CATIA.Application')
while ($true) {
    foreach ($job in Get-ChildItem -LiteralPath $root -Directory -Filter 'otriform.????????') {
        $dir = $job.FullName
        $ready = Join-Path $dir 'ready'
        if (!(Test-Path -LiteralPath $ready)) { continue }
        Rename-Item -LiteralPath $ready -NewName 'working'
        $doc = $null
        try {
            if ($catia.Documents.Count -ne 0) { throw 'Close all documents in the dedicated CATIA session.' }
            $product = Join-Path $dir 'product.txt'
            $toPart = Test-Path -LiteralPath (Join-Path $dir 'source.stp')
            if ($toPart) {
                $source = Join-Path $dir 'source.stp'
            } elseif (Test-Path -LiteralPath $product) {
                $name = [IO.File]::ReadAllText($product)
                if ($name -notmatch '^[^\\/:*?"<>|\r\n]+\.CATProduct$') { throw 'Invalid product name.' }
                $source = Join-Path $root $name
            } else {
                $source = Join-Path $dir 'source.CATPart'
            }
            $doc = $catia.Documents.Open($source)
            if ($toPart) {
                if (!$doc.Part) { throw 'STEP did not open as a part.' }
                $doc.SaveAs((Join-Path $dir 'result.CATPart'))
            } else {
                $doc.ExportData((Join-Path $dir 'result.stp'), 'stp')
            }
            $doc.Close()
            $doc = $null
            New-Item -Path (Join-Path $dir 'done') -ItemType File | Out-Null
        } catch {
            Write-Warning $_.Exception.Message
            if ($doc) { $doc.Close() }
            if (Test-Path -LiteralPath $dir) {
                New-Item -Path (Join-Path $dir 'error') -ItemType File | Out-Null
            }
        }
    }
    Start-Sleep -Milliseconds 400
}

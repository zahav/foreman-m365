function Compare-ForemanFindings {
    [CmdletBinding()]param([Parameter(Mandatory)]$Expected, [Parameter(Mandatory)]$Actual)
    $rank = @{Informational = 0; Low = 1; Medium = 2; High = 3; Critical = 4 }
    $matched = @(); $missing = @(); $below = @(); $unexpected = @()
    $expectedIds = @($Expected.requiredFindings | ForEach-Object id)
    foreach ($item in @($Expected.requiredFindings)) {
        $candidates = @($Actual.findings | Where-Object { $_.id -eq $item.id -and $_.category -eq $item.category })
        if ($candidates.Count -eq 0) { $missing += $item.id; continue }
        if ($rank[[string]$candidates[0].severity] -lt $rank[[string]$item.minimumSeverity]) { $below += $item.id; continue }
        $matched += $item.id
    }
    foreach ($item in @($Actual.findings)) { if ($item.id -notin $expectedIds) { $unexpected += $item.id } }
    [pscustomobject]@{Matched = @($matched); Missing = @($missing); BelowMinimumSeverity = @($below); Unexpected = @($unexpected); RequiredCount = @($Expected.requiredFindings).Count }
}

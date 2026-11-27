# SPDX-License-Identifier: AGPL-3.0-only
# CNBetaWin3.4.5 词条及强化分配基于 Remielle rmctl/src/rand_properties.zig。
# Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
# See ../vendor/remielle/LICENSE.
# 输出定向创建的 ZON 文本；仅点击应用后才会修改在线库存。
param(
    [Parameter(Mandatory)][ValidateRange(1, 4294967295)][uint32]$PlayerUid,
    [ValidateRange(1, 40)][int]$Count = 1,
    [string]$OutputPath = ''
)
$ErrorActionPreference = 'Stop'
$suitPath = Join-Path $PSScriptRoot '../assets/cnbeta345/filecfg/EquipmentSuitTemplateTb.zon'
$suits = @(foreach ($match in (Select-String -LiteralPath $suitPath -Pattern '^\s*\.id = (\d+),$')) {
    [int]$match.Matches[0].Groups[1].Value
})
if ($suits.Count -eq 0) { throw '未找到 CNBetaWin3.4.5 驱动盘套装。' }

# 键、适用主词条槽、主词条基础值、副词条基础值（0 表示不可用）。
$stats = @(
    @(11103, '1', 550, 112),  @(11102, '456', 750, 300),
    @(12103, '2', 79, 19),    @(12102, '456', 750, 300),
    @(13103, '3', 46, 15),    @(13102, '456', 1200, 480),
    @(20103, '4', 600, 240),  @(21103, '4', 1200, 480),
    @(23203, '', 0, 9),       @(23103, '5', 600, 0),
    @(31203, '4', 23, 9),     @(31402, '6', 750, 0),
    @(30502, '6', 1500, 0),   @(12202, '6', 450, 0),
    @(31503, '5', 750, 0),    @(31603, '5', 750, 0),
    @(31703, '5', 750, 0),    @(31803, '5', 750, 0),
    @(31903, '5', 750, 0),    @(32303, '5', 750, 0)
)
$entries = for ($i = 0; $i -lt $Count; $i++) {
    $slot = Get-Random -Minimum 1 -Maximum 7
    $id = (Get-Random -InputObject $suits) + 40 + $slot
    $choices = @($stats | Where-Object { $_[1].Contains([string]$slot) })
    $main = $choices[(Get-Random -Minimum 0 -Maximum $choices.Count)]
    $pool = @($stats | Where-Object { $_[0] -ne $main[0] -and $_[3] -gt 0 })
    $indices = @(0..($pool.Count - 1) | Get-Random -Count 4)
    $properties = @(".{ .key = $($main[0]), .base_value = $($main[2]), .add_value = 1 }")
    $totalUpgrades = Get-Random -Minimum 4 -Maximum 6
    $upgrades = @(0, 0, 0, 0)
    1..$totalUpgrades | ForEach-Object { $upgrades[(Get-Random -Minimum 0 -Maximum 4)]++ }
    foreach ($j in 0..3) {
        $stat = $pool[$indices[$j]]
        $properties += ".{ .key = $($stat[0]), .base_value = $($stat[3]), .add_value = $(1 + $upgrades[$j]) }"
    }
    ".{ .id = $id, .level = 15, .star = 5, .properties = .{ $($properties -join ', ') } }"
}
$result = ".{ .uid = $PlayerUid, .operation = .{ .discs = .{ $($entries -join ', ') } } }"
if ($OutputPath) {
    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
    [IO.File]::WriteAllText($resolved, $result + "`n", [Text.UTF8Encoding]::new($false))
} else {
    $result
}

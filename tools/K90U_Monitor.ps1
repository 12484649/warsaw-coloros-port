# K90U_Monitor.ps1 - Real-time Redmi K90 Ultra (warsaw) ColorOS 17 Desktop Monitor
# Uses built-in Windows WPF + ADB. Zero extra dependencies.
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

$adbCandidates = @(
    "E:\museeee\Warsaw_ColorOS17_V1_Flash\bin\windows\adb.exe",
    "E:\museeee\K90U 4.0.11.0[862DE]\bin\windows\adb.exe",
    "adb"
)
$script:ADB = "adb"
foreach ($c in $adbCandidates) {
    if ($c -eq "adb" -or (Test-Path -LiteralPath $c)) {
        $script:ADB = $c
        break
    }
}

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Redmi K90 Ultra 实时监控面板" Height="640" Width="560"
        WindowStartupLocation="CenterScreen" Background="#111318" Foreground="#E5E7EB"
        ResizeMode="CanMinimize" FontFamily="Microsoft YaHei UI">
    <Window.Resources>
        <Style TargetType="Border" x:Key="Card">
            <Setter Property="Background" Value="#1B1F27"/>
            <Setter Property="CornerRadius" Value="12"/>
            <Setter Property="Padding" Value="14,12"/>
            <Setter Property="Margin" Value="0,0,0,10"/>
        </Style>
        <Style TargetType="Button" x:Key="FanBtn">
            <Setter Property="Background" Value="#262C38"/>
            <Setter Property="Foreground" Value="#F3F4F6"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Padding" Value="10,6"/>
            <Setter Property="Margin" Value="0,0,6,0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontSize" Value="12"/>
        </Style>
    </Window.Resources>
    <Grid Margin="16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Header -->
        <DockPanel Grid.Row="0" Margin="0,0,0,12">
            <StackPanel>
                <TextBlock Text="Redmi K90 Ultra (warsaw) 实时监控" FontSize="19" FontWeight="Bold" Foreground="#38BDF8"/>
                <TextBlock x:Name="TxtDevice" Text="等待 ADB 连接..." FontSize="12" Foreground="#9CA3AF" Margin="0,2,0,0"/>
            </StackPanel>
            <Border x:Name="BadgeConn" DockPanel.Dock="Right" Background="#374151" CornerRadius="10" Padding="10,4" VerticalAlignment="Center">
                <TextBlock x:Name="TxtConn" Text="未连接" FontSize="12" FontWeight="SemiBold" Foreground="#F9FAFB"/>
            </Border>
        </DockPanel>

        <!-- Power & Battery Card -->
        <Border Grid.Row="1" Style="{StaticResource Card}">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                    <TextBlock Text="电量" FontSize="11" Foreground="#9CA3AF"/>
                    <TextBlock x:Name="TxtLevel" Text="--%" FontSize="22" FontWeight="Bold" Foreground="#4ADE80"/>
                </StackPanel>
                <StackPanel Grid.Column="1">
                    <TextBlock Text="实时电流" FontSize="11" Foreground="#9CA3AF"/>
                    <TextBlock x:Name="TxtCurrent" Text="-- mA" FontSize="20" FontWeight="Bold" Foreground="#FBBF24"/>
                </StackPanel>
                <StackPanel Grid.Column="2">
                    <TextBlock Text="估算功率" FontSize="11" Foreground="#9CA3AF"/>
                    <TextBlock x:Name="TxtPower" Text="-- W" FontSize="20" FontWeight="Bold" Foreground="#38BDF8"/>
                </StackPanel>
                <StackPanel Grid.Column="3">
                    <TextBlock Text="电池温度" FontSize="11" Foreground="#9CA3AF"/>
                    <TextBlock x:Name="TxtTemp" Text="-- °C" FontSize="20" FontWeight="Bold" Foreground="#FB7185"/>
                </StackPanel>
            </Grid>
        </Border>

        <!-- Cooling Fan Card -->
        <Border Grid.Row="2" Style="{StaticResource Card}">
            <StackPanel>
                <DockPanel Margin="0,0,0,8">
                    <TextBlock Text="主动散热风扇 (dsu_fand)" FontSize="13" FontWeight="SemiBold" Foreground="#E5E7EB"/>
                    <TextBlock x:Name="TxtFanInfo" DockPanel.Dock="Right" Text="模式: --  档位: --  机身: --" FontSize="12" Foreground="#38BDF8"/>
                </DockPanel>
                <StackPanel Orientation="Horizontal">
                    <Button x:Name="BtnFanAuto" Content="自动温控" Style="{StaticResource FanBtn}"/>
                    <Button x:Name="BtnFan0" Content="关 (0)" Style="{StaticResource FanBtn}"/>
                    <Button x:Name="BtnFan1" Content="1档" Style="{StaticResource FanBtn}"/>
                    <Button x:Name="BtnFan2" Content="2档" Style="{StaticResource FanBtn}"/>
                    <Button x:Name="BtnFan3" Content="3档" Style="{StaticResource FanBtn}"/>
                    <Button x:Name="BtnFan4" Content="4档满速" Style="{StaticResource FanBtn}"/>
                </StackPanel>
            </StackPanel>
        </Border>

        <!-- CPU & Memory Card -->
        <Border Grid.Row="3" Style="{StaticResource Card}">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                    <TextBlock Text="CPU 占用 (8核=800%)" FontSize="11" Foreground="#9CA3AF"/>
                    <TextBlock x:Name="TxtCpu" Text="--%" FontSize="18" FontWeight="Bold" Foreground="#A78BFA"/>
                </StackPanel>
                <StackPanel Grid.Column="1">
                    <TextBlock Text="内存已用 / 总计" FontSize="11" Foreground="#9CA3AF"/>
                    <TextBlock x:Name="TxtMem" Text="-- / -- MB" FontSize="16" FontWeight="Bold" Foreground="#60A5FA"/>
                </StackPanel>
                <StackPanel Grid.Column="2">
                    <TextBlock Text="快充 / 崩溃监测" FontSize="11" Foreground="#9CA3AF"/>
                    <TextBlock x:Name="TxtHealth" Text="--" FontSize="14" FontWeight="Bold" Foreground="#4ADE80"/>
                </StackPanel>
            </Grid>
        </Border>

        <!-- Top Processes -->
        <Border Grid.Row="4" Style="{StaticResource Card}">
            <DockPanel>
                <TextBlock DockPanel.Dock="Top" Text="实时高耗电 / CPU 进程 Top 6" FontSize="13" FontWeight="SemiBold" Foreground="#E5E7EB" Margin="0,0,0,6"/>
                <TextBox x:Name="TxtTop" IsReadOnly="True" Background="#111318" Foreground="#D1D5DB"
                         BorderThickness="0" FontFamily="Consolas" FontSize="12" Padding="8"
                         VerticalScrollBarVisibility="Auto" Text="等待数据..."/>
            </DockPanel>
        </Border>

        <!-- Footer -->
        <DockPanel Grid.Row="5">
            <TextBlock x:Name="TxtFooter" Text="刷新间隔: 2.0s  |  ADB: 自动检测" FontSize="11" Foreground="#6B7280" VerticalAlignment="Center"/>
            <CheckBox x:Name="ChkTopmost" DockPanel.Dock="Right" Content="窗口置顶" Foreground="#9CA3AF" FontSize="11" VerticalAlignment="Center"/>
        </DockPanel>
    </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$win = [Windows.Markup.XamlReader]::Load($reader)

$TxtDevice  = $win.FindName("TxtDevice")
$TxtConn    = $win.FindName("TxtConn")
$BadgeConn  = $win.FindName("BadgeConn")
$TxtLevel   = $win.FindName("TxtLevel")
$TxtCurrent = $win.FindName("TxtCurrent")
$TxtPower   = $win.FindName("TxtPower")
$TxtTemp    = $win.FindName("TxtTemp")
$TxtFanInfo = $win.FindName("TxtFanInfo")
$TxtCpu     = $win.FindName("TxtCpu")
$TxtMem     = $win.FindName("TxtMem")
$TxtHealth  = $win.FindName("TxtHealth")
$TxtTop     = $win.FindName("TxtTop")
$TxtFooter  = $win.FindName("TxtFooter")
$ChkTopmost = $win.FindName("ChkTopmost")

$ChkTopmost.Add_Checked({ $win.Topmost = $true })
$ChkTopmost.Add_Unchecked({ $win.Topmost = $false })

function Set-FanMode([string]$mode) {
    Start-Process -FilePath $script:ADB -ArgumentList @("shell", "printf 'SET $mode\n' | nc -U /dev/socket/dsu_fan") -NoNewWindow -ErrorAction SilentlyContinue
}
$win.FindName("BtnFanAuto").Add_Click({ Set-FanMode "auto" })
$win.FindName("BtnFan0").Add_Click({ Set-FanMode "0" })
$win.FindName("BtnFan1").Add_Click({ Set-FanMode "1" })
$win.FindName("BtnFan2").Add_Click({ Set-FanMode "2" })
$win.FindName("BtnFan3").Add_Click({ Set-FanMode "3" })
$win.FindName("BtnFan4").Add_Click({ Set-FanMode "4" })

# Background polling via Runspace so UI never stutters
$script:State = [hashtable]::Synchronized(@{
    Connected = $false
    Model = ""
    Device = ""
    SeLinux = ""
    Level = "--"
    CurrentMa = 0
    VoltageMv = 0
    TempC = "--"
    FastChg = ""
    FanLine = ""
    CpuText = "--"
    MemText = "--"
    CrashCount = 0
    TopText = "等待手机连接..."
    LastTime = ""
})

$rs = [runspacefactory]::CreateRunspace()
$rs.Open()
$ps = [powershell]::Create()
$ps.Runspace = $rs
[void]$ps.AddScript({
    param($adb, $st)
    $cmd = "echo M=`$(getprop ro.product.model); echo D=`$(getprop ro.product.device); echo SE=`$(getenforce); echo BATT; dumpsys battery | grep -E 'Battery current|ChargeFastCharger|ChargerTechnology|level:|voltage:|temperature:|status:'; echo FAN; printf 'GET\n' | nc -U /dev/socket/dsu_fan 2>/dev/null; echo TOP; top -b -n 1 -s 1 -o %CPU,PID,USER,ARGS | head -n 11; echo CRASH; logcat -d -b crash -t 20 | grep -c 'FATAL EXCEPTION'"
    while ($true) {
        try {
            $pinfo = New-Object System.Diagnostics.ProcessStartInfo
            $pinfo.FileName = $adb
            $pinfo.Arguments = "shell `"$cmd`""
            $pinfo.RedirectStandardOutput = $true
            $pinfo.RedirectStandardError = $true
            $pinfo.UseShellExecute = $false
            $pinfo.CreateNoWindow = $true
            $proc = [System.Diagnostics.Process]::Start($pinfo)
            $out = $proc.StandardOutput.ReadToEnd()
            $proc.WaitForExit(4000) | Out-Null

            if ($proc.ExitCode -eq 0 -and $out -match "BATT") {
                $st.Connected = $true
                if ($out -match "M=([^\r\n]+)") { $st.Model = $Matches[1].Trim() }
                if ($out -match "D=([^\r\n]+)") { $st.Device = $Matches[1].Trim() }
                if ($out -match "SE=([^\r\n]+)") { $st.SeLinux = $Matches[1].Trim() }
                if ($out -match "level:\s*(\d+)") { $st.Level = $Matches[1] }
                if ($out -match "Battery current\s*:\s*(-?\d+)") { $st.CurrentMa = [math]::Round([double]$Matches[1] / 1000.0, 0) }
                if ($out -match "voltage:\s*(\d+)") { $st.VoltageMv = [int]$Matches[1] }
                if ($out -match "temperature:\s*(\d+)") { $st.TempC = ([double]$Matches[1] / 10.0).ToString("0.1") }
                $fc = ($out -match "ChargeFastCharger:\s*true")
                $st.FastChg = if ($fc) { "快充中" } else { "常规" }

                if ($out -match "FAN\r?\n([^\r\n]+)") { $st.FanLine = $Matches[1].Trim() }
                if ($out -match "(\d+)%cpu\s+(\d+)%user\s+\d+%nice\s+(\d+)%sys\s+(\d+)%idle") {
                    $used = [int]$Matches[2] + [int]$Matches[3]
                    $st.CpuText = "$used% (U:$($Matches[2]) S:$($Matches[3]))"
                }
                if ($out -match "Mem:\s+(\d+)M total,\s+(\d+)M used") {
                    $st.MemText = "$($Matches[2]) / $($Matches[1]) MB"
                }
                if ($out -match "TOP\r?\n([\s\S]*?)\r?\nCRASH\r?\n(\d+)") {
                    $topLines = ($Matches[1] -split "`r?`n") | Where-Object { $_ -notmatch "^Tasks:|^  Mem:|^ Swap:|^\d+%cpu" } | Select-Object -First 7
                    $st.TopText = ($topLines -join "`r`n")
                    $st.CrashCount = [int]$Matches[2]
                }
                $st.LastTime = (Get-Date).ToString("HH:mm:ss")
            } else {
                $st.Connected = $false
            }
        } catch {
            $st.Connected = $false
        }
        Start-Sleep -Milliseconds 1800
    }
}).AddArgument($script:ADB).AddArgument($script:State)
$async = $ps.BeginInvoke()

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(800)
$timer.Add_Tick({
    if ($script:State.Connected) {
        $TxtConn.Text = "已连接"
        $BadgeConn.Background = "#166534"
        $TxtDevice.Text = "$($script:State.Model) ($($script:State.Device))  |  SELinux: $($script:State.SeLinux)"
        $TxtLevel.Text = "$($script:State.Level)%"
        $ma = $script:State.CurrentMa
        $TxtCurrent.Text = "$ma mA"
        $watts = [math]::Round([math]::Abs($ma) * ($script:State.VoltageMv / 1000.0) / 1000.0, 1)
        $TxtPower.Text = "$watts W"
        $TxtTemp.Text = "$($script:State.TempC) °C"
        $TxtFanInfo.Text = if ($script:State.FanLine) { $script:State.FanLine } else { "未读取到风扇服务" }
        $TxtCpu.Text = $script:State.CpuText
        $TxtMem.Text = $script:State.MemText
        if ($script:State.CrashCount -ge 3) {
            $TxtHealth.Text = "⚠ 异常崩溃 ($($script:State.CrashCount))"
            $TxtHealth.Foreground = "#F87171"
        } else {
            $TxtHealth.Text = "$($script:State.FastChg) · 0 异常"
            $TxtHealth.Foreground = "#4ADE80"
        }
        $TxtTop.Text = $script:State.TopText
        $TxtFooter.Text = "最近刷新: $($script:State.LastTime)  |  ADB: $($script:ADB)"
    } else {
        $TxtConn.Text = "未连接"
        $BadgeConn.Background = "#7F1D1D"
        $TxtDevice.Text = "等待手机开启 USB 调试并连接电脑..."
    }
})
$timer.Start()

$win.Add_Closed({
    $timer.Stop()
    try { $ps.Stop(); $rs.Close() } catch {}
})
[void]$win.ShowDialog()

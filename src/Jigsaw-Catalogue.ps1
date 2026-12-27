<#
.SYNOPSIS
    Jigsaw Catalogue - Keep track of a jigsaw collection: pictures, pieces, done or not done, lent out and wish list.

.DESCRIPTION
    PowerShell/WPF tool for cataloguing a jigsaw puzzle collection.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Jigsaw Catalogue v<version>\" release folders, their zips and
                                        "Jigsaw Catalogue.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Jigsaw Catalogue

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Jigsaw Catalogue v<version>".
$script:AppName     = 'Jigsaw Catalogue'
$script:AppVersion  = '1.06'
$script:Description = 'PowerShell/WPF tool for cataloguing a jigsaw puzzle collection'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Jigsaw-Catalogue'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Jigsaw-Catalogue'   # taskbar ID; the shortcut made by New-JigsawCatalogueShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Jigsaw Catalogue v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Private tools: <project>\Data, beside Source\ and
       Builds\, so nothing is written to the unencrypted drive. Never inside Source\ (keeps
       personal data out of git) or a release folder (each version has its own, so data kept
       there would be left behind by the next version). #>
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    # Source\src\<script> or Builds\<App> v<x.yy>\<script>: <project> is two levels up.
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')   # an unpacked release zip somewhere else
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms, System.IO.Compression, System.IO.Compression.FileSystem

# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}


# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen BitmapImage for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look = 'Light'
        View = 'Pictures'        # Pictures or List
        Sort = '0'               # index into the Sort list
        Window = ''              # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($s.Contains($p.Name)) { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows). Used from the next start.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no Windows look setting saved: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:Palette = if ($script:Dark) {
    @{ Page = '#121715'; Card = '#1A211E'; Line = '#2C3833'; ScrollThumb = '#2C3833'; Ink = '#E5ECE8'; Soft = '#98A8A0'; Accent = '#4FA37A'; AccentInk = '#FFFFFF'
       Field = '#101513'; Hover = '#222C28'; Select = '#1F3B2F'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#7FB2E5'; Band = '#161D1A' }
} else {
    @{ Page = '#F3F6F4'; Card = '#FFFFFF'; Line = '#D6DFDA'; ScrollThumb = '#839089'; Ink = '#1A2420'; Soft = '#56665E'; Accent = '#2E6B4F'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Hover = '#ECF4EF'; Select = '#D5E8DD'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#1F68A8'; Band = '#E8EFEB' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('JcDwm' -as [type])) { Add-Type -Namespace '' -Name 'JcDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][JcDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...). #>
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}

# The little x inside a type-in box empties it (any TextBox using the ClearBox style).
[Windows.EventManager]::RegisterClassHandler([Windows.Controls.TextBox], [Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{
        param($s, $e)
        if ($e.OriginalSource -is [Windows.Controls.Button] -and $e.OriginalSource.Name -eq 'ClearX') { $s.Clear(); [void]$s.Focus(); $e.Handled = $true }
    })

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes (ClearBox has
# its own clear button), tick boxes, drop-down lists, list rows and menus.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ClearBox" TargetType="TextBox" BasedOn="{StaticResource {x:Type TextBox}}">
      <Setter Property="Height" Value="32"/><Setter Property="Padding" Value="8,0,30,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <Grid>
            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            <Button x:Name="ClearX" Content="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Top"
                    Margin="0,4,4,0" Width="22" Height="22" Padding="0" Cursor="Hand" ToolTip="Clear" Focusable="False">
              <Button.Template><ControlTemplate TargetType="Button">
                <Border x:Name="C" Background="Transparent" CornerRadius="4"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="C" Property="Background" Value="{Hover}"/></Trigger></ControlTemplate.Triggers>
              </ControlTemplate></Button.Template>
            </Button>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="Text" Value=""><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsReadOnly" Value="True"><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <TextBox x:Name="MsgInput" Style="{StaticResource ClearBox}" Height="34" Margin="0,12,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}

function Read-AppText {
    <# Asks for a line of text. Returns it, or $null when cancelled. #>
    param([string]$Text, [string]$Title = $script:AppName, [string]$Value = '', [string]$YesText = 'OK', [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $box = $w.FindName('MsgInput'); $box.Visibility = 'Visible'; $box.Text = $Value
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText; $no.Content = 'Cancel'
    $script:MsgAnswer = $null
    $yes.Add_Click({ $script:MsgAnswer = $box.Text; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    $w.Add_ContentRendered({ $box.Focus(); $box.SelectAll() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Jigsaw-Catalogue.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Catalogue, pictures and settings: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Jigsaw Catalogue keeps a list of a jigsaw puzzle collection: a picture of each box, who made it, how many pieces, where it's kept, whether it's been done (and when), who it's lent to, and a wish list of ones you haven't got yet.
## Adding jigsaws
Add jigsaw (or Ctrl+N) opens a form: the name, the maker, the number of pieces (500, 1000, 1500 and 2000 are a click away; type anything else, such as 2 x 1000), where it's kept and any notes. The arrow beside Maker and Where kept lists the ones you've used before. The x inside a box empties it. While the catalogue is empty, Add a jigsaw in the list does the same.
- Tick Not got yet: it's on the wish list for a jigsaw you'd like but haven't got.
- Tick Done on for one that's been done and type the date (Today puts in today's date).
## Pictures
Choose picture... picks a photo or a picture of the box, Paste uses a picture you've copied (from a web page, say), and you can also drag a picture file onto the picture space. Remove picture takes it off. Pictures are copied into the catalogue (made smaller if they're very big), so the original can be moved or deleted.

=== Your jigsaws
## The list
- The tabs show My jigsaws (everything you've got), Not done yet, Done, Lent out, the Wish list and All.
- Find shows only the jigsaws with all the words you type (in the name, maker, pieces, where kept, notes or who it's lent to); Clear empties it.
- Maker shows one maker's jigsaws.
- Sort puts them in order of name, maker, pieces, when they were done or when they were added.
- Pictures and List switch between a wall of pictures and a list.
## Done, lent out and the wish list
Pick a jigsaw to see it on the right.
- Mark as done ticks it off with today's date (Edit... changes the date); Not done after all takes the tick away.
- Lend... asks who it's going to; Back home brings it back.
- Got it moves a jigsaw from the wish list into your collection.
- Pick one for me chooses a jigsaw you haven't done yet (and haven't lent out) at random.
- Remove takes a jigsaw out of the catalogue for good, with its picture.

=== Importing
## Importing a list you already have
Import... reads an Access database (.accdb or .mdb), an Excel workbook (.xlsx or .xls) or a CSV file. It works out which column is which from the headings (such as Name, Manufacturer, No of Pieces, Location, Lent Out, Comments and Photo) and shows what it found before anything is added. While the catalogue is empty, Import a list... in the list does the same.
- Pictures: when the list names a picture file, it's looked for in the folder you pick (a Pictures folder beside the list is picked for you). Pictures stored inside an Access database are taken out of it too. A jigsaw with no picture named is matched with a picture file of the same name.
- A Location of "Not got" (or "wish list") puts that jigsaw on the wish list.
- Jigsaws already in the catalogue (the same name and maker) are skipped, so importing the same list twice doesn't add them twice.
Reading Access and Excel files needs Microsoft's Access Database Engine, which comes with Microsoft Office (or free from Microsoft). CSV files always work.

=== More
## Exporting and printing
Export... saves a spreadsheet (CSV, opens in Excel) or a web page with the pictures, to print or send to someone. When the list is narrowed down by a tab, Maker or Find, it asks whether to save just those or everything.
## Backups
Backup... saves the whole catalogue with its pictures as one zip file. Restore a backup puts one back; the catalogue as it was is saved first (in the Backups folder in the catalogue's folder), just in case.
## Look
The Look button switches between Light, Dark and the same as Windows, from the next start.
## Where your catalogue is kept
Everything is kept in %APPDATA%\Jigsaw Catalogue on this PC: catalogue.json, the Pictures folder and the settings. About shows the full path.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region CORE
# ---------------------------------------------------------------------------
#  A jigsaw that updates its row or tile when it changes (C#). Pictures are
#  read small and in the background (IsAsync bindings), so a big collection
#  opens quickly.
# ---------------------------------------------------------------------------
if (-not ('JcCore.Jigsaw' -as [type])) {
    $refs = @([Windows.Media.ImageSource].Assembly.Location, [Windows.DependencyObject].Assembly.Location, [System.Xaml.XamlReader].Assembly.Location)
    Add-Type -ReferencedAssemblies $refs -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Text.RegularExpressions;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace JcCore {
public class Jigsaw : INotifyPropertyChanged {
    public static string PicturesDir = "";
    public event PropertyChangedEventHandler PropertyChanged;
    /// <summary>Tells the screen everything about this jigsaw may have changed.</summary>
    public void Changed() { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs("")); }
    public void PictureChanged() { thumb = null; Changed(); }

    public string Id { get; set; }
    public string Name { get; set; }
    public string Maker { get; set; }
    public string Pieces { get; set; }
    public string Place { get; set; }
    public bool Wanted { get; set; }
    public bool Done { get; set; }
    /// <summary>yyyy-MM-dd, or empty.</summary>
    public string DoneOn { get; set; }
    public bool Lent { get; set; }
    public string LentTo { get; set; }
    public string Notes { get; set; }
    /// <summary>The picture's file name in the Pictures folder, or empty.</summary>
    public string Picture { get; set; }
    /// <summary>yyyy-MM-dd</summary>
    public string Added { get; set; }

    public string PicturePath { get { return string.IsNullOrEmpty(Picture) ? null : Path.Combine(PicturesDir, Picture); } }
    public bool HasPicture { get { string p = PicturePath; return p != null && File.Exists(p); } }

    ImageSource thumb;
    public ImageSource Thumb { get { if (thumb == null) thumb = Load(PicturePath, 400); return thumb; } }
    public ImageSource Big { get { return Load(PicturePath, 900); } }

    public static ImageSource Load(string path, int width) {
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return null;
        try {
            byte[] bytes = File.ReadAllBytes(path);
            int pw = 0;
            try {
                BitmapDecoder d = BitmapDecoder.Create(new MemoryStream(bytes), BitmapCreateOptions.DelayCreation | BitmapCreateOptions.IgnoreColorProfile, BitmapCacheOption.None);
                pw = d.Frames[0].PixelWidth;
            } catch { /* size unknown: load it at full size */ }
            BitmapImage b = new BitmapImage();
            b.BeginInit();
            b.CacheOption = BitmapCacheOption.OnLoad;
            b.CreateOptions = BitmapCreateOptions.IgnoreColorProfile;
            if (width > 0 && pw > width) b.DecodePixelWidth = width;
            b.StreamSource = new MemoryStream(bytes);
            b.EndInit();
            b.Freeze();
            return b;
        } catch { return null; }
    }

    static bool AllDigits(string s) { return !string.IsNullOrEmpty(s) && Regex.IsMatch(s, "^[0-9]+$"); }
    public string PiecesText {
        get {
            string p = (Pieces ?? "").Trim();
            if (p.Length == 0) return "";
            if (p.IndexOf("piece", StringComparison.OrdinalIgnoreCase) >= 0) return p;
            return p + " pieces";
        }
    }
    /// <summary>For sorting: 2 x 1000 counts as 2000, 500 and 1000 as 1500.</summary>
    public int PiecesNumber {
        get {
            string p = (Pieces ?? "").ToLowerInvariant();
            Match m = Regex.Match(p, "^\\s*([0-9]+)\\s*x\\s*([0-9]+)");
            if (m.Success) return int.Parse(m.Groups[1].Value) * int.Parse(m.Groups[2].Value);
            int total = 0;
            foreach (Match n in Regex.Matches(p, "[0-9]+")) { int v; if (int.TryParse(n.Value, out v)) total += v; }
            return total;
        }
    }
    public string Info {
        get {
            System.Collections.Generic.List<string> parts = new System.Collections.Generic.List<string>();
            if (!string.IsNullOrEmpty(Maker)) parts.Add(Maker);
            if (PiecesText.Length > 0) parts.Add(PiecesText);
            return string.Join("  ·  ", parts);
        }
    }
    public string DoneOnText {
        get {
            DateTime d;
            if (DateTime.TryParseExact(DoneOn ?? "", "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out d)) return d.ToString("d MMM yyyy", CultureInfo.CurrentCulture);
            return "";
        }
    }
    public string AddedText {
        get {
            DateTime d;
            if (DateTime.TryParseExact(Added ?? "", "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out d)) return d.ToString("d MMM yyyy", CultureInfo.CurrentCulture);
            return "";
        }
    }
    /// <summary>Wish, Lent, Done or Todo: picks the colour of the status line.</summary>
    public string StatusKind { get { return Wanted ? "Wish" : Lent ? "Lent" : Done ? "Done" : "Todo"; } }
    public string Status {
        get {
            if (Wanted) return "On the wish list";
            if (Lent) return string.IsNullOrEmpty(LentTo) ? "Lent out" : "Lent to " + LentTo;
            if (Done) return DoneOnText.Length > 0 ? "Done " + DoneOnText : "Done";
            return "Not done yet";
        }
    }
    public string SearchText { get { return (Name + " " + Maker + " " + Pieces + " " + Place + " " + Notes + " " + LentTo).ToLowerInvariant(); } }
    public string SortDone { get { return Done ? (DoneOn ?? "0") : ""; } }
}
}
'@
}
#endregion CORE

#region CATALOGUE
# ---------------------------------------------------------------------------
#  The catalogue: catalogue.json and the Pictures folder in the data folder
# ---------------------------------------------------------------------------
$script:CataloguePath = Join-Path $script:DataDir 'catalogue.json'
$script:PicturesDir   = Join-Path $script:DataDir 'Pictures'
$script:BackupsDir    = Join-Path $script:DataDir 'Backups'
[JcCore.Jigsaw]::PicturesDir = $script:PicturesDir
$script:Jigsaws = New-Object 'System.Collections.ObjectModel.ObservableCollection[JcCore.Jigsaw]'
$script:Tab = 'Mine'

function ConvertTo-Jigsaw($o) {
    $j = New-Object JcCore.Jigsaw
    $j.Id = if ($o.Id) { [string]$o.Id } else { [guid]::NewGuid().ToString('N') }
    foreach ($p in 'Name', 'Maker', 'Pieces', 'Place', 'DoneOn', 'LentTo', 'Notes', 'Picture', 'Added') { $j.$p = [string]$o.$p }
    foreach ($p in 'Wanted', 'Done', 'Lent') { $j.$p = [bool]$o.$p }
    return $j
}

function Read-Catalogue {
    $script:Jigsaws.Clear()
    if (-not (Test-Path -LiteralPath $script:CataloguePath)) { return }
    $raw = Get-Content -LiteralPath $script:CataloguePath -Raw -Encoding UTF8
    if (-not $raw.Trim()) { return }
    $items = @($raw | ConvertFrom-Json)
    foreach ($o in $items) { foreach ($x in @($o)) { if ($x.Name) { $script:Jigsaws.Add((ConvertTo-Jigsaw $x)) } } }
    # One copy of the catalogue as it was when the app started, in case of a slip.
    try { Copy-Item -LiteralPath $script:CataloguePath -Destination (Join-Path $script:DataDir 'catalogue.previous.json') -Force } catch { Write-AppLog "No previous copy: $($_.Exception.Message)" }
}

function Save-Catalogue {
    $list = foreach ($j in $script:Jigsaws) {
        [ordered]@{ Id = $j.Id; Name = $j.Name; Maker = $j.Maker; Pieces = $j.Pieces; Place = $j.Place; Wanted = $j.Wanted; Done = $j.Done; DoneOn = $j.DoneOn
                    Lent = $j.Lent; LentTo = $j.LentTo; Notes = $j.Notes; Picture = $j.Picture; Added = $j.Added }
    }
    $json = if (@($list).Count) { ConvertTo-Json -InputObject @($list) -Depth 3 } else { '[]' }
    $tmp = "$script:CataloguePath.tmp"
    [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding $false))
    if (Test-Path -LiteralPath $script:CataloguePath) { [IO.File]::Replace($tmp, $script:CataloguePath, [NullString]::Value) } else { [IO.File]::Move($tmp, $script:CataloguePath) }
}

function Get-Norm([string]$Text) { return ([regex]::Replace("$Text".ToLowerInvariant(), '[^a-z0-9]', '')) }
function Get-JigsawKey($Name, $Maker) { return (Get-Norm $Name) + '|' + (Get-Norm $Maker) }

function Save-PictureFile {
    <# Copies a picture into the Pictures folder as <id>.jpg, no wider or taller than 1600 px.
       $Source is a file path or a BitmapSource (pasted). Returns the file name, or '' if it couldn't be read. #>
    param($Source, [string]$Id)
    if (-not (Test-Path -LiteralPath $script:PicturesDir)) { New-Item -ItemType Directory -Path $script:PicturesDir -Force | Out-Null }
    try {
        if ($Source -is [Windows.Media.Imaging.BitmapSource]) { $bmp = $Source }
        else {
            $bytes = [IO.File]::ReadAllBytes([string]$Source)
            $dec = [Windows.Media.Imaging.BitmapDecoder]::Create((New-Object IO.MemoryStream (, $bytes)), 'IgnoreColorProfile', 'OnLoad')
            $bmp = $dec.Frames[0]
        }
        $max = 1600
        $scale = [Math]::Min(1.0, $max / [Math]::Max($bmp.PixelWidth, $bmp.PixelHeight))
        if ($scale -lt 1.0) { $bmp = New-Object Windows.Media.Imaging.TransformedBitmap $bmp, (New-Object Windows.Media.ScaleTransform $scale, $scale) }
        if ($bmp.Format -ne [Windows.Media.PixelFormats]::Bgr24 -and $bmp.Format -ne [Windows.Media.PixelFormats]::Bgr32) {
            # Transparent parts (a PNG) go white, not black.
            $dv = New-Object Windows.Media.DrawingVisual; $dc = $dv.RenderOpen()
            $rect = New-Object Windows.Rect 0, 0, $bmp.PixelWidth, $bmp.PixelHeight
            $dc.DrawRectangle([Windows.Media.Brushes]::White, $null, $rect); $dc.DrawImage($bmp, $rect); $dc.Close()
            $rt = New-Object Windows.Media.Imaging.RenderTargetBitmap $bmp.PixelWidth, $bmp.PixelHeight, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
            $rt.Render($dv); $bmp = $rt
        }
        $enc = New-Object Windows.Media.Imaging.JpegBitmapEncoder
        $enc.QualityLevel = 90
        $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
        $name = "$Id.jpg"
        $fs = [IO.File]::Create((Join-Path $script:PicturesDir $name))
        try { $enc.Save($fs) } finally { $fs.Close() }
        return $name
    } catch {
        Write-AppLog "Picture couldn't be read ($Source): $($_.Exception.Message)"
        return ''
    }
}

function Remove-PictureFile([string]$Name) {
    if (-not $Name) { return }
    $p = Join-Path $script:PicturesDir $Name
    try { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force } } catch { Write-AppLog "Couldn't remove $p : $($_.Exception.Message)" }
}

function Get-KnownValue([string]$Property) {
    return @($script:Jigsaws | ForEach-Object { $_.$Property } | Where-Object { $_ -and "$_".Trim() } | ForEach-Object { "$_".Trim() } | Sort-Object -Unique)
}
function Get-CommonPlace {
    <# The place most jigsaws are kept, for a new one; '' when none are kept anywhere yet. #>
    $g = @($script:Jigsaws | Where-Object { $_.Place -and -not $_.Wanted } | Group-Object Place | Sort-Object Count -Descending | Select-Object -First 1)
    if ($g.Count) { return [string]$g[0].Name } else { return '' }
}

function New-MenuResource([Windows.FrameworkElement]$Anchor) {
    <# A pop-up menu isn't inside the window, so it gets the window's styles this way. #>
    $rd = New-Object Windows.ResourceDictionary
    $win = [Windows.Window]::GetWindow($Anchor)
    if ($win) { $rd.MergedDictionaries.Add($win.Resources) }
    return $rd
}
#endregion CATALOGUE

#region EDIT
# ---------------------------------------------------------------------------
#  Add or edit a jigsaw
# ---------------------------------------------------------------------------
$script:EditXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="860" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <Grid x:Name="Root" Margin="22,18,22,16">
    <Grid.ColumnDefinitions><ColumnDefinition Width="300"/><ColumnDefinition Width="22"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <StackPanel>
      <Border x:Name="PicDrop" CornerRadius="8" Background="{Band}" Height="240" ClipToBounds="True" AllowDrop="True">
        <Grid>
          <StackPanel x:Name="PicHint" HorizontalAlignment="Center" VerticalAlignment="Center">
            <TextBlock Text="&#xE8B9;" FontFamily="Segoe MDL2 Assets" FontSize="40" Foreground="{Soft}" Opacity="0.6" HorizontalAlignment="Center"/>
            <TextBlock Text="No picture yet" Foreground="{Soft}" FontSize="12" Margin="0,8,0,0" HorizontalAlignment="Center"/>
            <TextBlock Text="Drag a picture file here" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center"/>
          </StackPanel>
          <Image x:Name="PicImage" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
        </Grid>
      </Border>
      <WrapPanel Margin="0,10,0,0">
        <Button x:Name="BtnChoosePic" Content="Choose picture..." Style="{StaticResource Small}" Margin="0,0,6,6"/>
        <Button x:Name="BtnPastePic" Content="Paste" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Use a picture you've copied"/>
        <Button x:Name="BtnRemovePic" Content="Remove picture" Style="{StaticResource Small}" Margin="0,0,6,6"/>
      </WrapPanel>
    </StackPanel>
    <StackPanel Grid.Column="2">
      <TextBlock Text="Name" Style="{StaticResource Label}" Margin="0,0,0,4"/>
      <TextBox x:Name="EdName" Style="{StaticResource ClearBox}"/>
      <Grid Margin="0,0,0,0">
        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <StackPanel>
          <TextBlock Text="Maker" Style="{StaticResource Label}"/>
          <DockPanel>
            <Button x:Name="BtnMakers" DockPanel.Dock="Right" Style="{StaticResource Icon}" Content="&#xE70D;" Margin="6,0,0,0" ToolTip="Makers you've used before"/>
            <TextBox x:Name="EdMaker" Style="{StaticResource ClearBox}"/>
          </DockPanel>
        </StackPanel>
        <StackPanel Grid.Column="2">
          <TextBlock Text="Pieces" Style="{StaticResource Label}"/>
          <TextBox x:Name="EdPieces" Style="{StaticResource ClearBox}"/>
        </StackPanel>
      </Grid>
      <WrapPanel x:Name="PieceButtons" HorizontalAlignment="Right" Margin="0,6,0,0">
        <Button Content="500" Style="{StaticResource Small}" Tag="500"/>
        <Button Content="1000" Style="{StaticResource Small}" Tag="1000"/>
        <Button Content="1500" Style="{StaticResource Small}" Tag="1500"/>
        <Button Content="2000" Style="{StaticResource Small}" Tag="2000" Margin="0"/>
      </WrapPanel>
      <TextBlock Text="Where it's kept" Style="{StaticResource Label}"/>
      <DockPanel>
        <Button x:Name="BtnPlaces" DockPanel.Dock="Right" Style="{StaticResource Icon}" Content="&#xE70D;" Margin="6,0,0,0" ToolTip="Places you've used before"/>
        <TextBox x:Name="EdPlace" Style="{StaticResource ClearBox}"/>
      </DockPanel>
      <CheckBox x:Name="EdWanted" Content="Not got yet: it's on the wish list" Margin="0,12,0,0"/>
      <DockPanel Margin="0,10,0,0">
        <CheckBox x:Name="EdDone" Content="Done on" Margin="0" VerticalAlignment="Center" Width="100"/>
        <Button x:Name="BtnToday" DockPanel.Dock="Right" Content="Today" Style="{StaticResource Small}" Margin="6,0,0,0"/>
        <TextBox x:Name="EdDoneOn" Style="{StaticResource ClearBox}" ToolTip="The date it was done, such as 14 Mar 2025 (or leave it empty)"/>
      </DockPanel>
      <DockPanel Margin="0,10,0,0">
        <CheckBox x:Name="EdLent" Content="Lent to" Margin="0" VerticalAlignment="Center" Width="100"/>
        <TextBox x:Name="EdLentTo" Style="{StaticResource ClearBox}" ToolTip="Who has it (or leave it empty)"/>
      </DockPanel>
      <TextBlock Text="Notes" Style="{StaticResource Label}"/>
      <TextBox x:Name="EdNotes" Style="{StaticResource ClearBox}" Height="70" AcceptsReturn="True" TextWrapping="Wrap" VerticalContentAlignment="Top" Padding="8,6,30,6" VerticalScrollBarVisibility="Auto"/>
    </StackPanel>
    <DockPanel Grid.Row="1" Grid.ColumnSpan="3" Margin="0,18,0,0">
      <TextBlock x:Name="EdMessage" Foreground="{Bad}" VerticalAlignment="Center" TextWrapping="Wrap"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
    </DockPanel>
  </Grid>
</Window>
'@

function ConvertTo-IsoDate([string]$Text) {
    <# '14 Mar 2025', '14/03/2025', '2025-03-14' ... -> '2025-03-14'. '' for empty, $null if it can't be read. #>
    $t = "$Text".Trim()
    if (-not $t) { return '' }
    $d = [datetime]::MinValue
    if ([datetime]::TryParseExact($t, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$d)) { return $d.ToString('yyyy-MM-dd') }
    if ([datetime]::TryParse($t, [Globalization.CultureInfo]::CurrentCulture, 'AllowWhiteSpaces', [ref]$d)) { return $d.ToString('yyyy-MM-dd') }
    if ([datetime]::TryParse($t, [Globalization.CultureInfo]::InvariantCulture, 'AllowWhiteSpaces', [ref]$d)) { return $d.ToString('yyyy-MM-dd') }
    return $null
}

function Format-ShortDate([string]$Iso) {
    $d = [datetime]::MinValue
    if ([datetime]::TryParseExact("$Iso", 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$d)) { return $d.ToString('d MMM yyyy') }
    return ''
}

function Show-ValueMenu {
    <# A drop-down of earlier values under a small arrow button; picking one fills the box. #>
    param([Windows.Controls.Button]$Button, [Windows.Controls.TextBox]$Box, [string[]]$Values, [string]$Empty)
    $menu = New-Object Windows.Controls.ContextMenu
    $menu.Resources = New-MenuResource $Button
    if (-not $Values.Count) { $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $Empty; $mi.IsEnabled = $false; [void]$menu.Items.Add($mi) }
    foreach ($v in $Values) {
        $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $v; $mi.Tag = $Box
        $mi.Add_Click({ $this.Tag.Text = [string]$this.Header; $this.Tag.Focus() | Out-Null; $this.Tag.CaretIndex = $this.Tag.Text.Length })
        [void]$menu.Items.Add($mi)
    }
    $menu.PlacementTarget = $Box; $menu.Placement = 'Bottom'; $menu.MinWidth = $Box.ActualWidth
    $menu.IsOpen = $true
}

function Show-EditJigsaw {
    <# Opens the form for a new jigsaw ($J = $null) or an existing one. Returns the jigsaw saved, or $null. #>
    param([JcCore.Jigsaw]$J, [switch]$Wanted)
    $w = New-XamlWindow $script:EditXaml.Replace('STYLES', $script:Styles) $script:Window
    $isNew = -not $J
    $w.Title = if ($isNew) { 'Add a jigsaw' } else { "Edit: $($J.Name)" }
    $f = @{}
    foreach ($n in 'PicDrop', 'PicHint', 'PicImage', 'BtnChoosePic', 'BtnPastePic', 'BtnRemovePic', 'EdName', 'BtnMakers', 'EdMaker', 'EdPieces', 'PieceButtons', 'BtnPlaces', 'EdPlace',
                   'EdWanted', 'EdDone', 'BtnToday', 'EdDoneOn', 'EdLent', 'EdLentTo', 'EdNotes', 'EdMessage', 'BtnSave', 'BtnCancel') { $f[$n] = $w.FindName($n) }
    # The picture: the file it has now, or a new choice still to be copied in on Save.
    $state = @{ NewPicture = $null; RemovePicture = $false; Saved = $null }
    $showPic = {
        $img = $null
        if ($state.NewPicture -is [Windows.Media.Imaging.BitmapSource]) { $img = $state.NewPicture }
        elseif ($state.NewPicture) { $img = [JcCore.Jigsaw]::Load([string]$state.NewPicture, 700) }
        elseif (-not $state.RemovePicture -and $J -and $J.HasPicture) { $img = [JcCore.Jigsaw]::Load($J.PicturePath, 700) }
        $f.PicImage.Source = $img
        $f.PicHint.Visibility = if ($img) { 'Collapsed' } else { 'Visible' }
        $f.BtnRemovePic.IsEnabled = [bool]$img
    }
    if ($J) {
        $f.EdName.Text = $J.Name; $f.EdMaker.Text = $J.Maker; $f.EdPieces.Text = $J.Pieces; $f.EdPlace.Text = $J.Place
        $f.EdWanted.IsChecked = $J.Wanted; $f.EdDone.IsChecked = $J.Done; $f.EdDoneOn.Text = Format-ShortDate $J.DoneOn
        $f.EdLent.IsChecked = $J.Lent; $f.EdLentTo.Text = $J.LentTo; $f.EdNotes.Text = $J.Notes
    } else {
        $f.EdPieces.Text = '1000'
        $f.EdWanted.IsChecked = [bool]$Wanted
        $f.EdPlace.Text = if ($Wanted) { '' } else { (Get-CommonPlace) }
    }
    & $showPic
    $isImage = { param($p) [IO.Path]::GetExtension("$p").ToLowerInvariant() -in '.jpg', '.jpeg', '.png', '.bmp', '.gif', '.tif', '.tiff', '.webp', '.jfif' }
    $f.BtnChoosePic.Add_Click({
            $dlg = New-Object Microsoft.Win32.OpenFileDialog
            $dlg.Title = 'Choose a picture of the jigsaw'
            $dlg.Filter = 'Pictures|*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif;*.tiff;*.webp;*.jfif|All files|*.*'
            if ($dlg.ShowDialog($w)) { $state.NewPicture = $dlg.FileName; $state.RemovePicture = $false; & $showPic }
        })
    $f.BtnPastePic.Add_Click({
            if ([Windows.Clipboard]::ContainsImage()) { $state.NewPicture = [Windows.Clipboard]::GetImage(); $state.RemovePicture = $false; & $showPic }
            elseif ([Windows.Clipboard]::ContainsFileDropList()) {
                $p = @([Windows.Clipboard]::GetFileDropList() | Where-Object { & $isImage $_ } | Select-Object -First 1)[0]
                if ($p) { $state.NewPicture = $p; $state.RemovePicture = $false; & $showPic } else { $f.EdMessage.Text = 'What you copied isn''t a picture.' }
            } else { $f.EdMessage.Text = 'Nothing to paste: copy a picture first (right-click a picture on a web page and Copy image, say).' }
        })
    $f.BtnRemovePic.Add_Click({ $state.NewPicture = $null; $state.RemovePicture = $true; & $showPic })
    $f.PicDrop.Add_DragOver({ param($s, $e) $e.Effects = if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { 'Copy' } else { 'None' }; $e.Handled = $true })
    $f.PicDrop.Add_Drop({
            param($s, $e)
            $p = @($e.Data.GetData([Windows.DataFormats]::FileDrop) | Where-Object { & $isImage $_ } | Select-Object -First 1)[0]
            if ($p) { $state.NewPicture = $p; $state.RemovePicture = $false; & $showPic } else { $f.EdMessage.Text = 'That isn''t a picture file.' }
        })
    $f.BtnMakers.Add_Click({ Show-ValueMenu $f.BtnMakers $f.EdMaker (Get-KnownValue 'Maker') 'No makers yet' })
    $f.BtnPlaces.Add_Click({ Show-ValueMenu $f.BtnPlaces $f.EdPlace (Get-KnownValue 'Place') 'No places yet' })
    foreach ($b in $f.PieceButtons.Children) { $b.Add_Click({ $f.EdPieces.Text = [string]$this.Tag }) }
    $f.BtnToday.Add_Click({ $f.EdDoneOn.Text = (Get-Date).ToString('d MMM yyyy'); $f.EdDone.IsChecked = $true })
    $f.EdDone.Add_Checked({ if (-not $f.EdDoneOn.Text) { $f.EdDoneOn.Text = (Get-Date).ToString('d MMM yyyy') } })
    $f.EdDoneOn.Add_TextChanged({ if ($f.EdDoneOn.Text.Trim()) { $f.EdDone.IsChecked = $true } })
    $f.EdLentTo.Add_TextChanged({ if ($f.EdLentTo.Text.Trim()) { $f.EdLent.IsChecked = $true } })
    $f.BtnCancel.Add_Click({ $w.Close() })
    $f.BtnSave.Add_Click({
            $name = $f.EdName.Text.Trim()
            if (-not $name) { $f.EdMessage.Text = 'Give the jigsaw a name.'; $f.EdName.Focus() | Out-Null; return }
            $done = [bool]$f.EdDone.IsChecked
            $doneOn = if ($done) { ConvertTo-IsoDate $f.EdDoneOn.Text } else { '' }
            if ($null -eq $doneOn) { $f.EdMessage.Text = 'The date it was done can''t be read: type it like 14 Mar 2025, or leave it empty.'; $f.EdDoneOn.Focus() | Out-Null; return }
            $key = Get-JigsawKey $name $f.EdMaker.Text
            $twin = @($script:Jigsaws | Where-Object { $_ -ne $J -and (Get-JigsawKey $_.Name $_.Maker) -eq $key } | Select-Object -First 1)[0]
            if ($twin -and -not (Show-AppMessage "There's already a jigsaw called $($twin.Name)$(if ($twin.Maker) { " by $($twin.Maker)" }) in the catalogue. Save this one as well?" 'Already there' 'Save it too' 'Go back' $w)) { return }
            $target = $J
            if (-not $target) {
                $target = New-Object JcCore.Jigsaw
                $target.Id = [guid]::NewGuid().ToString('N'); $target.Added = (Get-Date).ToString('yyyy-MM-dd')
            }
            $target.Name = $name; $target.Maker = $f.EdMaker.Text.Trim(); $target.Pieces = $f.EdPieces.Text.Trim(); $target.Place = $f.EdPlace.Text.Trim()
            $target.Wanted = [bool]$f.EdWanted.IsChecked; $target.Done = $done; $target.DoneOn = $doneOn
            $target.Lent = [bool]$f.EdLent.IsChecked; $target.LentTo = if ($target.Lent) { $f.EdLentTo.Text.Trim() } else { '' }
            $target.Notes = $f.EdNotes.Text.Trim()
            if ($state.NewPicture) {
                $old = $target.Picture
                $target.Picture = ''
                Remove-PictureFile $old
                $target.Picture = Save-PictureFile $state.NewPicture $target.Id
                if (-not $target.Picture) { [void](Show-AppMessage 'That picture couldn''t be read, so the jigsaw was saved without it.' 'Picture' 'OK' $null $w) }
            } elseif ($state.RemovePicture -and $target.Picture) { $old = $target.Picture; $target.Picture = ''; Remove-PictureFile $old }
            $target.PictureChanged()
            $state.Saved = $target
            $w.Close()
        })
    $w.Add_ContentRendered({ $f.EdName.Focus() | Out-Null })
    [void]$w.ShowDialog()
    return $state.Saved
}
#endregion EDIT

#region IMPORT
# ---------------------------------------------------------------------------
#  Import from Access, Excel or CSV
# ---------------------------------------------------------------------------
# Which heading means which field. Earlier lines win; each column is used once.
$script:ColumnRules = @(
    @{ Field = 'Name';    Pattern = '^(name|title|jigsaw|puzzle|jigsaw ?name|puzzle ?name|jigsaw ?title|puzzle ?title)$' }
    @{ Field = 'DoneOn';  Pattern = '(done|completed|finished|made) ?(on|date|when)|date ?(done|completed|finished)|when ?done' }
    @{ Field = 'LentTo';  Pattern = 'lent ?to|borrow|who ?has' }
    @{ Field = 'Maker';   Pattern = 'manufacturer|maker|brand|^make$|made ?by|publisher|company' }
    @{ Field = 'Pieces';  Pattern = 'piece|pcs|^size$' }
    @{ Field = 'Wanted';  Pattern = 'wish|wanted|^want' }
    @{ Field = 'Place';   Pattern = 'location|where|place|kept|stored|shelf' }
    @{ Field = 'Lent';    Pattern = 'lent|loan' }
    @{ Field = 'Done';    Pattern = '^(done|completed|complete|finished|made)\??$' }
    @{ Field = 'Picture'; Pattern = 'photo|picture|image|^pic|cover' }
    @{ Field = 'Notes';   Pattern = 'comment|note|remark|description' }
    @{ Field = 'Name';    Pattern = 'name|title' }
)
$script:FieldWords = [ordered]@{ Name = 'Name'; Maker = 'Maker'; Pieces = 'Pieces'; Place = 'Where kept'; Wanted = 'Wish list'; Done = 'Done'; DoneOn = 'Done on'
                                 Lent = 'Lent out'; LentTo = 'Lent to'; Notes = 'Notes'; Picture = 'Picture' }

function Get-ColumnMap([string[]]$Columns) {
    $map = [ordered]@{}; $used = @{}
    foreach ($rule in $script:ColumnRules) {
        if ($map.Contains($rule.Field)) { continue }
        foreach ($c in $Columns) {
            if ($used.ContainsKey($c)) { continue }
            if ("$c".Trim().ToLowerInvariant() -match $rule.Pattern) { $map[$rule.Field] = $c; $used[$c] = $true; break }
        }
    }
    return $map
}

function Test-Yes($Value) {
    $t = "$Value".Trim().ToLowerInvariant()
    return $t -in 'true', 'yes', 'y', '1', '-1', 'x', 'done', 'lent', [string][char]0x2713, [string][char]0x2714
}
function Test-YesNoText($Value) { return "$Value".Trim().ToLowerInvariant() -in 'true', 'false', 'yes', 'no', 'y', 'n', '1', '0', '-1', 'x', '' }

function Get-AceMissingText { return 'Reading Access and Excel files needs Microsoft''s Access Database Engine, which comes with Microsoft Office (or free from Microsoft as "Microsoft Access Database Engine"). Saving the list as a CSV file from Access or Excel works without it.' }

function Read-OleTable {
    <# Rows (hashtables) and column names from an Access table or Excel sheet through ACE OLE DB. #>
    param([string]$Path, [string]$Table)
    $ext = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    $props = switch ($ext) { '.xls' { ";Extended Properties='Excel 8.0;HDR=YES;IMEX=1'" } '.xlsx' { ";Extended Properties='Excel 12.0 Xml;HDR=YES;IMEX=1'" } '.xlsm' { ";Extended Properties='Excel 12.0 Macro;HDR=YES;IMEX=1'" } default { ';Mode=Read' } }
    $c = New-Object Data.OleDb.OleDbConnection "Provider=Microsoft.ACE.OLEDB.12.0;Data Source=$Path$props"
    try {
        $c.Open()
        if (-not $Table) {
            $names = @($c.GetSchema('Tables').Rows | Where-Object { $_.TABLE_TYPE -eq 'TABLE' -and $_.TABLE_NAME -notmatch '^MSys|^~|_xlnm|Print_Area|Print_Titles' } | ForEach-Object { [string]$_.TABLE_NAME })
            # Excel lists a sheet (Jigsaws$) and any named range over it (Jigsaws): keep only the sheet.
            if ($ext -ne '.accdb' -and $ext -ne '.mdb') { $names = @($names | Where-Object { $_ -match '\$''?$' -or $names -notcontains "$_`$" }) }
            return @{ Tables = $names }
        }
        $da = New-Object Data.OleDb.OleDbDataAdapter ("SELECT * FROM [{0}]" -f $Table.Replace(']', ']]')), $c
        $dt = New-Object Data.DataTable
        [void]$da.Fill($dt)
        $cols = @($dt.Columns | ForEach-Object { $_.ColumnName })
        $rows = foreach ($r in $dt.Rows) { $h = @{}; foreach ($col in $cols) { $v = $r[$col]; $h[$col] = if ($v -is [DBNull]) { '' } else { $v } }; $h }
        return @{ Columns = $cols; Rows = @($rows) }
    } finally { $c.Close() }
}

function Read-DaoTable {
    <# The same from an Access database through DAO, which can also take pictures out of
       Attachment fields (saved in $TempDir). $null if DAO isn't there. #>
    param([string]$Path, [string]$Table, [string]$TempDir)
    try { $engine = New-Object -ComObject 'DAO.DBEngine.120' } catch { Write-AppLog "Access (DAO) isn't available here: $($_.Exception.Message)"; return $null }
    $db = $null
    try {
        $db = $engine.OpenDatabase($Path, $false, $true)
        if (-not $Table) {
            $names = @(foreach ($t in $db.TableDefs) { if ($t.Name -notmatch '^MSys|^~' -and -not ($t.Attributes -band 0x80000002)) { [string]$t.Name } })
            return @{ Tables = $names }
        }
        $rs = $db.OpenRecordset($Table, 2, 4)   # dynaset, read only
        $cols = @(foreach ($fld in $rs.Fields) { [string]$fld.Name })
        $types = @{}; foreach ($fld in $rs.Fields) { $types[[string]$fld.Name] = [int]$fld.Type }
        $rows = New-Object Collections.Generic.List[hashtable]
        $n = 0
        while (-not $rs.EOF) {
            $n++
            $h = @{}
            foreach ($col in $cols) {
                if ($types[$col] -eq 101) {
                    # Attachment: save the first picture in it.
                    $h[$col] = ''
                    try {
                        $kids = $rs.Fields.Item($col).Value
                        if (-not $kids.EOF) {
                            $file = [string]$kids.Fields.Item('FileName').Value
                            $dir = Join-Path $TempDir "$n"
                            New-Item -ItemType Directory -Path $dir -Force | Out-Null
                            $out = Join-Path $dir ($file -replace '[\\/:*?"<>|]', '_')
                            $kids.Fields.Item('FileData').SaveToFile($out)
                            $h[$col] = $out
                        }
                        $kids.Close()
                    } catch { Write-AppLog "Attachment in row $n couldn't be read: $($_.Exception.Message)" }
                } else {
                    $v = $rs.Fields.Item($col).Value
                    $h[$col] = if ($null -eq $v -or $v -is [DBNull]) { '' } else { $v }
                }
            }
            $rows.Add($h)
            $rs.MoveNext()
        }
        $rs.Close()
        return @{ Columns = $cols; Rows = $rows.ToArray() }
    } finally {
        if ($db) { try { $db.Close() } catch { Write-Verbose 'close' } }
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($engine)
    }
}

function Select-AppChoice {
    <# Asks which of a few things to use; returns it or $null. #>
    param([string]$Text, [string[]]$Choices, [string]$Title = $script:AppName)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="460" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="ChText" TextWrapping="Wrap"/>
    <ListBox x:Name="ChList" Margin="0,12,0,0" MaxHeight="300" BorderBrush="{Line}" Background="{Field}" Padding="4"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
      <Button x:Name="ChOk" Content="Use this" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="ChCancel" Content="Cancel" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@
    $w = New-XamlWindow $x.Replace('STYLES', $script:Styles) $script:Window
    $w.Title = $Title
    $w.FindName('ChText').Text = $Text
    $list = $w.FindName('ChList'); foreach ($c in $Choices) { [void]$list.Items.Add($c) }; $list.SelectedIndex = 0
    $script:ChoiceAnswer = $null
    $w.FindName('ChOk').Add_Click({ $script:ChoiceAnswer = [string]$list.SelectedItem; $w.Close() })
    $list.Add_MouseDoubleClick({ $script:ChoiceAnswer = [string]$list.SelectedItem; $w.Close() })
    $w.FindName('ChCancel').Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    return $script:ChoiceAnswer
}

function Read-ImportFile {
    <# Reads a list file. Returns @{ Columns; Rows; Source } or $null (with a message shown). #>
    param([string]$Path, [string]$TempDir)
    $ext = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    $label = [IO.Path]::GetFileName($Path)
    if ($ext -eq '.csv' -or $ext -eq '.txt') {
        $rows = @(Import-Csv -LiteralPath $Path -Encoding UTF8)
        if (-not $rows.Count) { [void](Show-AppMessage "$label has no rows to import."); return $null }
        $cols = @($rows[0].PSObject.Properties.Name)
        $hashes = foreach ($r in $rows) { $h = @{}; foreach ($c in $cols) { $h[$c] = [string]$r.$c }; $h }
        return @{ Columns = $cols; Rows = @($hashes); Source = $label }
    }
    $isAccess = $ext -in '.accdb', '.mdb'
    $reader = $null
    if ($isAccess) {
        try { $tables = Read-DaoTable $Path '' $TempDir } catch { Write-AppLog "DAO couldn't open $Path : $($_.Exception.Message)"; $tables = $null }
        if ($tables) { $reader = 'Dao' }
    }
    if (-not $reader) {
        try { $tables = Read-OleTable $Path ''; $reader = 'Ole' }
        catch {
            Write-AppLog "ACE couldn't open $Path : $($_.Exception.Message)"
            if ($_.Exception.Message -match 'not registered|provider') { [void](Show-AppMessage (Get-AceMissingText) 'Import') }
            else { [void](Show-AppMessage "$label couldn't be read:`n`n$($_.Exception.Message)" 'Import') }
            return $null
        }
    }
    $names = @($tables.Tables)
    if (-not $names.Count) { [void](Show-AppMessage "$label has no tables or sheets to import." 'Import'); return $null }
    $read = {
        param($t)
        if ($reader -eq 'Dao') { Read-DaoTable $Path $t $TempDir } else { Read-OleTable $Path $t }
    }
    # The table or sheet with a Name column; ask when there's more than one.
    $good = New-Object Collections.Generic.List[string]
    $cache = @{}
    foreach ($t in $names) {
        try { $data = & $read $t; $cache[$t] = $data; if ((Get-ColumnMap $data.Columns).Contains('Name') -and @($data.Rows).Count) { $good.Add($t) } }
        catch { Write-AppLog "Couldn't read $t in $Path : $($_.Exception.Message)" }
    }
    if (-not $good.Count) { [void](Show-AppMessage "No table or sheet in $label has a column called Name or Title, so it can't tell which jigsaw is which. Give the column of names that heading and try again." 'Import'); return $null }
    $pick = $good[0]
    if ($good.Count -gt 1) {
        $pick = Select-AppChoice "$label has more than one list. Which one holds the jigsaws?" ($good.ToArray()) 'Import'
        if (-not $pick) { return $null }
    }
    $data = $cache[$pick]
    $shown = $pick.Trim("'").TrimEnd('$')
    return @{ Columns = $data.Columns; Rows = @($data.Rows); Source = "$label ($shown)" }
}

function Get-PictureIndex([string]$Folder) {
    <# Picture files in a folder (and its subfolders), by file name and by simplified name. #>
    $idx = @{ ByFile = @{}; ByNorm = @{} }
    if (-not $Folder -or -not (Test-Path -LiteralPath $Folder)) { return $idx }
    foreach ($fi in Get-ChildItem -LiteralPath $Folder -File -Recurse -ErrorAction SilentlyContinue) {
        if ($fi.Extension.ToLowerInvariant() -notin '.jpg', '.jpeg', '.png', '.bmp', '.gif', '.tif', '.tiff', '.webp', '.jfif') { continue }
        $k = $fi.Name.ToLowerInvariant(); if (-not $idx.ByFile.ContainsKey($k)) { $idx.ByFile[$k] = $fi.FullName }
        $n = Get-Norm $fi.BaseName; if ($n -and -not $idx.ByNorm.ContainsKey($n)) { $idx.ByNorm[$n] = $fi.FullName }
    }
    return $idx
}

function Resolve-ImportPicture([string]$Value, [string]$Name, $Index) {
    $v = "$Value".Trim()
    if ($v) {
        if ([IO.Path]::IsPathRooted($v) -and (Test-Path -LiteralPath $v)) { return $v }
        $leaf = [IO.Path]::GetFileName(($v -split '[;\r\n]')[0].Trim())
        if ($leaf -and $Index.ByFile.ContainsKey($leaf.ToLowerInvariant())) { return $Index.ByFile[$leaf.ToLowerInvariant()] }
        $n = Get-Norm ([IO.Path]::GetFileNameWithoutExtension($leaf)); if ($n -and $Index.ByNorm.ContainsKey($n)) { return $Index.ByNorm[$n] }
    }
    $n = Get-Norm $Name
    if ($n -and $Index.ByNorm.ContainsKey($n)) { return $Index.ByNorm[$n] }
    return $null
}

function ConvertFrom-ImportRow($Row, $Map) {
    <# One row of the list -> the values of a jigsaw (a hashtable), or $null for a row with no name. #>
    $get = { param($f) if ($Map.Contains($f)) { "$($Row[$Map[$f]])".Trim() } else { '' } }
    $name = & $get 'Name'
    if (-not $name) { return $null }
    $o = @{ Name = $name; Maker = (& $get 'Maker'); Pieces = (& $get 'Pieces'); Place = (& $get 'Place'); Notes = (& $get 'Notes'); Picture = (& $get 'Picture')
            Wanted = $false; Done = $false; DoneOn = ''; Lent = $false; LentTo = (& $get 'LentTo') }
    if ($o.Pieces -match '^\d+\.0+$') { $o.Pieces = $o.Pieces -replace '\.0+$', '' }
    if ($o.Place -match '^\s*(not ?got|wish|wanted|want|need|to buy|buy)') { $o.Wanted = $true; $o.Place = '' }
    if ($Map.Contains('Wanted') -and (Test-Yes (& $get 'Wanted'))) { $o.Wanted = $true }
    $lent = & $get 'Lent'
    if (Test-Yes $lent) { $o.Lent = $true } elseif ($lent -and -not (Test-YesNoText $lent)) { $o.Lent = $true; if (-not $o.LentTo) { $o.LentTo = $lent } }
    if ($o.LentTo) { $o.Lent = $true }
    $done = & $get 'Done'; $doneOn = & $get 'DoneOn'
    if (Test-Yes $done) { $o.Done = $true }
    elseif ($done -and -not (Test-YesNoText $done)) { $iso = ConvertTo-IsoDate $done; if ($iso) { $o.Done = $true; $o.DoneOn = $iso } }
    if ($doneOn) { $iso = ConvertTo-IsoDate ($doneOn -replace ' 00:00:00$', ''); if ($iso) { $o.Done = $true; $o.DoneOn = $iso } }
    return $o
}

$script:ImportXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="640" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="ImHead" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap"/>
    <TextBlock Text="Columns used" Style="{StaticResource Label}"/>
    <Border Style="{StaticResource Card}" Background="{Band}" Padding="12,8">
      <TextBlock x:Name="ImColumns" TextWrapping="Wrap" LineHeight="21"/>
    </Border>
    <TextBlock Text="Pictures" Style="{StaticResource Label}"/>
    <DockPanel>
      <Button x:Name="ImPicFolder" DockPanel.Dock="Right" Content="Pictures folder..." Style="{StaticResource Small}" Margin="10,0,0,0" VerticalAlignment="Top"/>
      <TextBlock x:Name="ImPictures" TextWrapping="Wrap"/>
    </DockPanel>
    <CheckBox x:Name="ImSkip" Content="Skip jigsaws already in the catalogue (the same name and maker)" IsChecked="True" Margin="0,14,0,0"/>
    <TextBlock x:Name="ImCount" Foreground="{Soft}" TextWrapping="Wrap" Margin="0,10,0,0"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="ImGo" Style="{StaticResource Accent}" MinWidth="100" IsDefault="True"/>
      <Button x:Name="ImCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Start-Import {
    param([string]$Path)   # given: skip the open box
    if (-not $Path) {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Import a list of jigsaws'
        $dlg.Filter = 'Lists (Access, Excel, CSV)|*.accdb;*.mdb;*.xlsx;*.xlsm;*.xls;*.csv|All files|*.*'
        if (-not $dlg.ShowDialog($script:Window)) { return }
        $Path = $dlg.FileName
    }
    $path = $Path
    $temp = Join-Path ([IO.Path]::GetTempPath()) ("Jigsaw Catalogue import " + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $temp -Force | Out-Null
    $script:Window.Cursor = [Windows.Input.Cursors]::Wait
    Set-Status "Reading $([IO.Path]::GetFileName($path))..."
    try { $data = Read-ImportFile $path $temp } finally { $script:Window.Cursor = $null; Set-Status '' }
    if (-not $data) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue; return }

    $map = Get-ColumnMap $data.Columns
    $rows = @(foreach ($r in $data.Rows) { $o = ConvertFrom-ImportRow $r $map; if ($o) { $o } })
    $dir = Split-Path -Parent $path
    $picFolder = if (Test-Path -LiteralPath (Join-Path $dir 'Pictures')) { Join-Path $dir 'Pictures' } else { $dir }

    $w = New-XamlWindow $script:ImportXaml.Replace('STYLES', $script:Styles) $script:Window
    $w.Title = 'Import'
    $f = @{}; foreach ($n in 'ImHead', 'ImColumns', 'ImPictures', 'ImPicFolder', 'ImSkip', 'ImCount', 'ImGo', 'ImCancel') { $f[$n] = $w.FindName($n) }
    $f.ImHead.Text = "$($rows.Count) jigsaw$(if ($rows.Count -ne 1) { 's' }) found in $($data.Source)"
    $lines = foreach ($k in $script:FieldWords.Keys) { if ($map.Contains($k)) { "$($script:FieldWords[$k])  ←  $($map[$k])" } }
    $unused = @($data.Columns | Where-Object { $map.Values -notcontains $_ })
    $f.ImColumns.Text = ($lines -join "`n") + $(if ($unused.Count) { "`nNot used: $($unused -join ', ')" } else { '' })
    $existing = @{}; foreach ($j in $script:Jigsaws) { $existing[(Get-JigsawKey $j.Name $j.Maker)] = $true }
    $st = @{ Folder = $picFolder; Go = $false }
    $refresh = {
        $idx = Get-PictureIndex $st.Folder
        $found = 0
        foreach ($o in $rows) { $o.PicturePath = Resolve-ImportPicture $o.Picture $o.Name $idx; if ($o.PicturePath) { $found++ } }
        $inside = @($rows | Where-Object { $_.PicturePath -and $_.PicturePath.StartsWith($temp, [StringComparison]::OrdinalIgnoreCase) }).Count
        $f.ImPictures.Text = "Found for $found of $($rows.Count)." + $(if ($inside) { " $inside of them come from inside the database." } else { '' }) + "`nLooked in: $($st.Folder)"
        $newRows = @($rows | Where-Object { -not ($f.ImSkip.IsChecked -and $existing.ContainsKey((Get-JigsawKey $_.Name $_.Maker))) })
        $new = $newRows.Count
        $wish = @($newRows | Where-Object { $_.Wanted }).Count
        $f.ImCount.Text = "$new will be added" + $(if ($rows.Count -ne $new) { " ($($rows.Count - $new) already in the catalogue)" } else { '' }) + $(if ($wish -eq 1) { ". 1 of them goes on the wish list." } elseif ($wish) { ". $wish of them go on the wish list." } else { '.' })
        $f.ImGo.Content = if ($new) { "Import $new" } else { 'Nothing to import' }
        $f.ImGo.IsEnabled = [bool]$new
    }
    & $refresh
    $f.ImPicFolder.Add_Click({
            $fd = New-Object HomeTools.FolderDialog
            $fd.Description = 'Choose the folder with the pictures of the jigsaws.'
            $fd.SelectedPath = $st.Folder
            if ($fd.ShowDialog() -eq 'OK') { $st.Folder = $fd.SelectedPath; & $refresh }
        })
    $f.ImSkip.Add_Click({ & $refresh })
    $f.ImGo.Add_Click({ $st.Go = $true; $w.Close() })
    $f.ImCancel.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    if (-not $st.Go) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue; return }

    # Add the jigsaws straight away; their pictures are copied in a few at a time after.
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $queue = New-Object Collections.Generic.Queue[object]
    $added = 0
    foreach ($o in $rows) {
        $key = Get-JigsawKey $o.Name $o.Maker
        if ($f.ImSkip.IsChecked -and $existing.ContainsKey($key)) { continue }
        $existing[$key] = $true
        $j = New-Object JcCore.Jigsaw
        $j.Id = [guid]::NewGuid().ToString('N'); $j.Added = $today
        foreach ($p in 'Name', 'Maker', 'Pieces', 'Place', 'DoneOn', 'LentTo', 'Notes') { $j.$p = [string]$o[$p] }
        $j.Wanted = $o.Wanted; $j.Done = $o.Done; $j.Lent = $o.Lent; $j.Picture = ''
        $script:Jigsaws.Add($j)
        $added++
        if ($o.PicturePath) { $queue.Enqueue(@{ Jigsaw = $j; Path = $o.PicturePath }) }
    }
    Save-Catalogue
    Update-Makers
    Show-Jigsaws
    Write-AppLog "Imported $added from $path ($($queue.Count) pictures)"
    if ($queue.Count) { Start-PictureJob $queue $temp "Added $added jigsaw$(if ($added -ne 1) { 's' }) from $($data.Source)" }
    else {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
        Set-Status "Added $added jigsaw$(if ($added -ne 1) { 's' }) from $($data.Source)." 'Good'
    }
}

function Start-PictureJob($Queue, [string]$TempDir, [string]$Done) {
    $ui = $script:UI
    $script:PicJob = @{ Queue = $Queue; Total = $Queue.Count; Count = 0; Temp = $TempDir; Done = $Done; Stop = $false }
    $ui.WorkPanel.Visibility = 'Visible'
    $ui.WorkBar.Maximum = $Queue.Count; $ui.WorkBar.Value = 0
    $ui.WorkLabel.Text = "Copying in pictures: 0 of $($Queue.Count)"
    $script:PicTimer.Start()
}

function Update-PictureJob {
    $job = $script:PicJob
    if (-not $job) { $script:PicTimer.Stop(); return }
    $ui = $script:UI
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($job.Queue.Count -and -not $job.Stop -and $sw.ElapsedMilliseconds -lt 120) {
        $item = $job.Queue.Dequeue()
        $job.Count++
        $name = Save-PictureFile $item.Path $item.Jigsaw.Id
        if ($name) { $item.Jigsaw.Picture = $name; $item.Jigsaw.PictureChanged() }
    }
    $ui.WorkBar.Value = $job.Count
    $ui.WorkLabel.Text = "Copying in pictures: $($job.Count) of $($job.Total)"
    if ($job.Queue.Count -and -not $job.Stop) { return }
    $script:PicTimer.Stop()
    $script:PicJob = $null
    Save-Catalogue
    Remove-Item -LiteralPath $job.Temp -Recurse -Force -ErrorAction SilentlyContinue
    $ui.WorkPanel.Visibility = 'Collapsed'
    Show-Detail
    $with = @($script:Jigsaws | Where-Object { $_.Picture }).Count
    Set-Status ("$($job.Done), with $($job.Count) picture$(if ($job.Count -ne 1) { 's' })." + $(if ($job.Stop) { ' Stopped before the rest of the pictures.' } else { '' }) + " $with of $($script:Jigsaws.Count) jigsaws have a picture.") 'Good'
}
#endregion IMPORT

#region EXPORT
# ---------------------------------------------------------------------------
#  Export: a spreadsheet (CSV) or a web page; backups
# ---------------------------------------------------------------------------
function Get-ExcelText([string]$Value) {
    <# Excel turns 1-2 into a date and 007 into 7: values like those are written as ="..." so they stay as typed. #>
    $v = "$Value"
    if ($v -match '^\s*[-+]?[\d\s./:,-]+\s*$' -and $v -notmatch '^[1-9]\d{0,14}$') { return '="' + $v.Replace('"', '""') + '"' }
    if ($v -match '^[=+\-@]') { return '="' + $v.Replace('"', '""') + '"' }
    return $v
}

function Get-ExportList {
    <# The jigsaws to export: the ones shown, or all of them (asked when the list is narrowed down). Returns $null when cancelled. #>
    param([string]$What)
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Jigsaws)
    $shown = @($view)
    $all = @($script:Jigsaws)
    if ($shown.Count -eq $all.Count) { return , $all }
    $choice = Select-AppChoice "The list shows $($shown.Count) of the $($all.Count) jigsaws. Which ones go in the $($What)?" @("Just the $($shown.Count) shown", "All $($all.Count) jigsaws") 'Export'
    if (-not $choice) { return $null }
    if ($choice -like 'Just*') { return , $shown } else { return , $all }
}

function Export-JigsawCsv {
    param([string]$Path)   # given: skip the save box
    $list = Get-ExportList 'spreadsheet'
    if ($null -eq $list) { return }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = 'Save the jigsaws as a spreadsheet'; $dlg.Filter = 'CSV spreadsheet (opens in Excel)|*.csv'; $dlg.FileName = "Jigsaws $((Get-Date).ToString('yyyy-MM-dd')).csv"
    if ($Path) { $dlg.FileName = $Path } elseif (-not $dlg.ShowDialog($script:Window)) { return }
    $sb = New-Object Text.StringBuilder
    $q = { param($s) '"' + "$s".Replace('"', '""') + '"' }
    [void]$sb.AppendLine((('Name', 'Maker', 'Pieces', 'Status', 'Done on', 'Where kept', 'Lent to', 'Wish list', 'Notes', 'Added') | ForEach-Object { & $q $_ }) -join ',')
    foreach ($j in ($list | Sort-Object Name)) {
        $vals = @($j.Name, $j.Maker, $j.Pieces, $j.Status, $j.DoneOnText, $j.Place, $(if ($j.Lent) { if ($j.LentTo) { $j.LentTo } else { 'Yes' } } else { '' }), $(if ($j.Wanted) { 'Yes' } else { '' }), ($j.Notes -replace '\r?\n', ' '), $j.AddedText)
        [void]$sb.AppendLine((($vals | ForEach-Object { & $q (Get-ExcelText $_) }) -join ','))
    }
    [IO.File]::WriteAllText($dlg.FileName, $sb.ToString(), (New-Object Text.UTF8Encoding $true))
    Set-Status "Saved $($list.Count) jigsaws to $($dlg.FileName)." 'Good'
}

function Get-HtmlThumb([JcCore.Jigsaw]$J) {
    <# The picture as a small JPEG data: address for the web page, or ''. #>
    if (-not $J.HasPicture) { return '' }
    try {
        $img = [JcCore.Jigsaw]::Load($J.PicturePath, 360)
        $enc = New-Object Windows.Media.Imaging.JpegBitmapEncoder; $enc.QualityLevel = 82
        $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($img))
        $ms = New-Object IO.MemoryStream; $enc.Save($ms)
        return 'data:image/jpeg;base64,' + [Convert]::ToBase64String($ms.ToArray())
    } catch { Write-AppLog "Couldn't make a picture for the web page from $($J.PicturePath): $($_.Exception.Message)"; return '' }
}

function Export-JigsawHtml {
    param([string]$Path)   # given: skip the save box
    $list = Get-ExportList 'web page'
    if ($null -eq $list) { return }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = 'Save the jigsaws as a web page'; $dlg.Filter = 'Web page|*.html'; $dlg.FileName = "Jigsaws $((Get-Date).ToString('yyyy-MM-dd')).html"
    if ($Path) { $dlg.FileName = $Path } elseif (-not $dlg.ShowDialog($script:Window)) { return }
    $script:Window.Cursor = [Windows.Input.Cursors]::Wait
    try {
        $enc = { param($s) [Net.WebUtility]::HtmlEncode("$s") }
        $mine = @($list | Where-Object { -not $_.Wanted } | Sort-Object Name)
        $wish = @($list | Where-Object { $_.Wanted } | Sort-Object Name)
        $done = @($mine | Where-Object { $_.Done }).Count
        $cards = {
            param($items)
            foreach ($j in $items) {
                $src = Get-HtmlThumb $j
                $pic = if ($src) { "<img src=`"$src`" alt=`"`">" } else { '<div class="nopic">No picture</div>' }
                $cls = switch ($j.StatusKind) { 'Done' { 'done' } 'Lent' { 'lent' } 'Wish' { 'wish' } default { 'todo' } }
                $where = if ($j.Place -and -not $j.Wanted) { "<div class=`"meta`">Kept: $(& $enc $j.Place)</div>" } else { '' }
                $notes = if ($j.Notes) { "<div class=`"meta`">$(& $enc $j.Notes)</div>" } else { '' }
                "<div class=`"card`">$pic<div class=`"name`">$(& $enc $j.Name)</div><div class=`"meta`">$(& $enc $j.Info)</div>$where$notes<div class=`"st $cls`">$(if ($j.Done -and -not $j.Wanted) { '&#10003; ' })$(& $enc $j.Status)</div></div>"
            }
        }
        $sections = New-Object Text.StringBuilder
        if ($mine.Count) { [void]$sections.Append("<h2>My jigsaws <span>$($mine.Count), $done done</span></h2><div class=`"grid`">$((& $cards $mine) -join '')</div>") }
        if ($wish.Count) { [void]$sections.Append("<h2>Wish list <span>$($wish.Count)</span></h2><div class=`"grid`">$((& $cards $wish) -join '')</div>") }
        $html = @"
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Jigsaws</title>
<style>
body{font-family:'Segoe UI',Arial,sans-serif;margin:24px;color:#1a2420;background:#f3f6f4}
h1{margin:0 0 4px;font-weight:600}.sub{color:#56665e;margin-bottom:18px}
h2{font-weight:600;margin:26px 0 12px;border-bottom:2px solid #2e6b4f;padding-bottom:4px}h2 span{font-size:14px;color:#56665e;font-weight:400}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(190px,1fr));gap:14px}
.card{background:#fff;border:1px solid #d6dfda;border-radius:8px;padding:8px;break-inside:avoid;page-break-inside:avoid}
.card img,.nopic{width:100%;height:140px;object-fit:cover;border-radius:6px;background:#e8efeb;display:block}
.nopic{display:flex;align-items:center;justify-content:center;color:#8a9890;font-size:13px}
.name{font-weight:600;margin-top:8px}.meta{color:#56665e;font-size:13px;margin-top:2px}
.st{font-size:13px;font-weight:600;margin-top:4px}.done{color:#1e8a57}.lent{color:#9a5b00}.wish{color:#1f68a8}.todo{color:#56665e}
@media print{body{background:#fff;margin:10mm}.card{border-color:#bbb}}
</style></head><body>
<h1>Jigsaws</h1><div class="sub">$($list.Count) jigsaws &middot; saved $((Get-Date).ToString('d MMMM yyyy')) from Jigsaw Catalogue</div>
$($sections.ToString())
</body></html>
"@
        [IO.File]::WriteAllText($dlg.FileName, $html, (New-Object Text.UTF8Encoding $false))
    } finally { $script:Window.Cursor = $null }
    Set-Status "Saved $($list.Count) jigsaws to $($dlg.FileName)." 'Good'
    if (-not $Path -and (Show-AppMessage "Saved the web page. Open it now?" 'Export' 'Open it' 'Not now')) { Start-Process $dlg.FileName }
}

function Save-Backup {
    param([string]$Path)   # given: skip the save box
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = 'Save a backup of the catalogue'; $dlg.Filter = 'Backup (zip)|*.zip'; $dlg.FileName = "Jigsaw Catalogue backup $((Get-Date).ToString('yyyy-MM-dd')).zip"
    if ($Path) { $dlg.FileName = $Path } elseif (-not $dlg.ShowDialog($script:Window)) { return }
    New-BackupZip $dlg.FileName
    Set-Status "Backup saved: $($dlg.FileName) ($($script:Jigsaws.Count) jigsaws)." 'Good'
}

function New-BackupZip([string]$Path) {
    Save-Catalogue
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
    $zip = [IO.Compression.ZipFile]::Open($Path, 'Create')
    try {
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $script:CataloguePath, 'catalogue.json')
        if (Test-Path -LiteralPath $script:PicturesDir) {
            foreach ($fi in Get-ChildItem -LiteralPath $script:PicturesDir -File) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $fi.FullName, "Pictures/$($fi.Name)", 'NoCompression') }
        }
    } finally { $zip.Dispose() }
}

function Restore-Backup {
    param([string]$Path)   # given: skip the open box
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = 'Restore a backup of the catalogue'; $dlg.Filter = 'Backup (zip)|*.zip'
    if ($Path) { $dlg.FileName = $Path } elseif (-not $dlg.ShowDialog($script:Window)) { return }
    $zip = $null
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($dlg.FileName)
        $cat = $zip.GetEntry('catalogue.json')
        if (-not $cat) { [void](Show-AppMessage "That zip isn't a Jigsaw Catalogue backup (it has no catalogue.json)." 'Restore'); return }
        $sr = New-Object IO.StreamReader $cat.Open(); $json = $sr.ReadToEnd(); $sr.Close()
        $count = @(@($json | ConvertFrom-Json) | ForEach-Object { $_ }).Count
        if (-not (Show-AppMessage "Put back the $count jigsaws in this backup? The catalogue you have now ($($script:Jigsaws.Count) jigsaws) is replaced, but it's saved first in the Backups folder, just in case." 'Restore' 'Restore' 'Cancel')) { return }
        if (-not (Test-Path -LiteralPath $script:BackupsDir)) { New-Item -ItemType Directory -Path $script:BackupsDir -Force | Out-Null }
        $before = Join-Path $script:BackupsDir "Before restore $((Get-Date).ToString('yyyy-MM-dd HHmmss')).zip"
        New-BackupZip $before
        if (Test-Path -LiteralPath $script:PicturesDir) { Remove-Item -LiteralPath $script:PicturesDir -Recurse -Force }
        New-Item -ItemType Directory -Path $script:PicturesDir -Force | Out-Null
        foreach ($e in $zip.Entries) {
            if ($e.FullName -match '^Pictures/([^/]+)$') { [IO.Compression.ZipFileExtensions]::ExtractToFile($e, (Join-Path $script:PicturesDir $Matches[1]), $true) }
        }
        [IO.File]::WriteAllText($script:CataloguePath, $json, (New-Object Text.UTF8Encoding $false))
    } finally { if ($zip) { $zip.Dispose() } }
    Read-Catalogue; Update-Makers; Show-Jigsaws
    Set-Status "Restored $($script:Jigsaws.Count) jigsaws. The catalogue from before is in $before." 'Good'
}
#endregion EXPORT

#region SCREEN
# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1280" Height="800" MinWidth="980" MinHeight="580" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="TileItem" TargetType="ListBoxItem" BasedOn="{StaticResource {x:Type ListBoxItem}}">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="8" CornerRadius="8" Margin="0,0,6,6" BorderThickness="1" BorderBrush="Transparent"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <ItemsPanelTemplate x:Key="TilePanel"><WrapPanel/></ItemsPanelTemplate>
    <ItemsPanelTemplate x:Key="RowPanel"><VirtualizingStackPanel/></ItemsPanelTemplate>
    <DataTemplate x:Key="TileTemplate">
      <StackPanel Width="190">
        <Border Height="136" CornerRadius="6" Background="{Band}" ClipToBounds="True">
          <Grid>
            <TextBlock Text="&#xE8B9;" FontFamily="Segoe MDL2 Assets" FontSize="30" Foreground="{Soft}" Opacity="0.5" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            <Image Source="{Binding Thumb, IsAsync=True}" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality"/>
            <Border x:Name="Tick" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="6" CornerRadius="11" Width="22" Height="22" Background="{Good}" Visibility="Collapsed" ToolTip="Done">
              <TextBlock Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="#FFFFFF" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
          </Grid>
        </Border>
        <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" Margin="2,8,2,0" ToolTip="{Binding Name}"/>
        <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="2,2,2,0"/>
        <TextBlock x:Name="St" Text="{Binding Status}" Foreground="{Soft}" FontSize="12" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" Margin="2,2,2,0"/>
      </StackPanel>
      <DataTemplate.Triggers>
        <DataTrigger Binding="{Binding Done}" Value="True"><Setter TargetName="Tick" Property="Visibility" Value="Visible"/></DataTrigger>
        <DataTrigger Binding="{Binding StatusKind}" Value="Done"><Setter TargetName="St" Property="Foreground" Value="{Good}"/></DataTrigger>
        <DataTrigger Binding="{Binding StatusKind}" Value="Lent"><Setter TargetName="St" Property="Foreground" Value="{Warn}"/></DataTrigger>
        <DataTrigger Binding="{Binding StatusKind}" Value="Wish"><Setter TargetName="St" Property="Foreground" Value="{Gold}"/></DataTrigger>
      </DataTemplate.Triggers>
    </DataTemplate>
    <DataTemplate x:Key="RowTemplate">
      <DockPanel>
        <Border DockPanel.Dock="Left" Width="84" Height="60" CornerRadius="6" Background="{Band}" Margin="0,0,14,0" ClipToBounds="True">
          <Grid>
            <TextBlock Text="&#xE8B9;" FontFamily="Segoe MDL2 Assets" FontSize="20" Foreground="{Soft}" Opacity="0.5" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            <Image Source="{Binding Thumb, IsAsync=True}" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality"/>
          </Grid>
        </Border>
        <TextBlock x:Name="St" DockPanel.Dock="Right" Text="{Binding Status}" Foreground="{Soft}" FontSize="13" FontWeight="SemiBold" VerticalAlignment="Center" Margin="12,0,6,0"/>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="{Binding Name}" FontWeight="SemiBold" FontSize="15" TextTrimming="CharacterEllipsis"/>
          <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,3,0,0"/>
        </StackPanel>
      </DockPanel>
      <DataTemplate.Triggers>
        <DataTrigger Binding="{Binding StatusKind}" Value="Done"><Setter TargetName="St" Property="Foreground" Value="{Good}"/></DataTrigger>
        <DataTrigger Binding="{Binding StatusKind}" Value="Lent"><Setter TargetName="St" Property="Foreground" Value="{Warn}"/></DataTrigger>
        <DataTrigger Binding="{Binding StatusKind}" Value="Wish"><Setter TargetName="St" Property="Foreground" Value="{Gold}"/></DataTrigger>
      </DataTemplate.Triggers>
    </DataTemplate>
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnPick" Content="Pick one for me" ToolTip="Choose a jigsaw you haven't done yet, at random"/>
          <Button x:Name="BtnImport" Content="Import..." ToolTip="Add the jigsaws from an Access database, an Excel workbook or a CSV file"/>
          <Button x:Name="BtnExport" Content="Export..." ToolTip="Save a spreadsheet or a web page to print or send"/>
          <Button x:Name="BtnBackup" Content="Backup..." ToolTip="Save or restore the whole catalogue with its pictures"/>
          <Button x:Name="BtnAdd" Style="{StaticResource Accent}" Margin="0" ToolTip="Ctrl+N">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE710;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Add jigsaw"/></StackPanel>
          </Button>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Jigsaw Catalogue" FontSize="20" FontWeight="SemiBold"/>
            <TextBlock x:Name="TxtSummary" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnLook" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <Grid Margin="16,14,16,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="400"/></Grid.ColumnDefinitions>

      <!-- Jigsaws -->
      <DockPanel>
        <ListBox x:Name="LstTabs" DockPanel.Dock="Top" BorderThickness="0" Background="Transparent" Margin="0,0,0,8" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
          <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
          <ListBox.ItemContainerStyle>
            <Style TargetType="ListBoxItem">
              <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="FontSize" Value="15"/>
              <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
                <Border x:Name="P" Background="Transparent" CornerRadius="6" Padding="10,5,10,3" Margin="0,0,6,4">
                  <StackPanel>
                    <ContentPresenter Margin="0,0,0,4"/>
                    <Border x:Name="U" Height="3" CornerRadius="2" Background="Transparent"/>
                  </StackPanel>
                </Border>
                <ControlTemplate.Triggers>
                  <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="P" Property="Background" Value="{Hover}"/></Trigger>
                  <Trigger Property="IsSelected" Value="True"><Setter Property="FontWeight" Value="SemiBold"/><Setter TargetName="U" Property="Background" Value="{Accent}"/><Setter TargetName="P" Property="Background" Value="{Card}"/></Trigger>
                </ControlTemplate.Triggers>
              </ControlTemplate></Setter.Value></Setter>
            </Style>
          </ListBox.ItemContainerStyle>
          <ListBox.ItemTemplate><DataTemplate>
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="{Binding Name}"/>
              <TextBlock Text="{Binding Count}" FontSize="12" FontWeight="Normal" Foreground="{Ink}" Opacity="0.7" VerticalAlignment="Center" Margin="6,1,0,0"/>
            </StackPanel>
          </DataTemplate></ListBox.ItemTemplate>
        </ListBox>
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <ComboBox x:Name="CmbMaker" Width="170" Margin="12,0,0,0" ToolTip="Show one maker's jigsaws"/>
            <TextBlock Text="Sort" Foreground="{Soft}" VerticalAlignment="Center" Margin="12,0,8,0"/>
            <ComboBox x:Name="CmbSort" Width="150" Margin="0">
              <ComboBoxItem Content="Name"/><ComboBoxItem Content="Maker"/><ComboBoxItem Content="Pieces"/><ComboBoxItem Content="Done most recently"/><ComboBoxItem Content="Added most recently"/>
            </ComboBox>
            <Button x:Name="BtnView" Style="{StaticResource Small}" Margin="12,0,0,0" MinWidth="80" ToolTip="Switch between a wall of pictures and a list"/>
          </StackPanel>
          <Button x:Name="BtnClearFind" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0" VerticalAlignment="Center" IsEnabled="False" ToolTip="Empty the find box"/>
          <Grid>
            <TextBox x:Name="TxtFind" Height="32" ToolTip="Show only jigsaws with these words (name, maker, pieces, where kept, notes or who it's lent to)"/>
            <StackPanel x:Name="TxtFindHint" Orientation="Horizontal" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
              <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
              <TextBlock Text="Find a jigsaw" Foreground="{Soft}" VerticalAlignment="Center"/>
            </StackPanel>
          </Grid>
        </DockPanel>
        <Border x:Name="WorkPanel" DockPanel.Dock="Top" Style="{StaticResource Card}" Padding="14,10" Margin="0,0,0,10" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="BtnStopWork" DockPanel.Dock="Right" Content="Stop" Style="{StaticResource Small}" Margin="14,0,0,0" VerticalAlignment="Center"/>
            <StackPanel VerticalAlignment="Center">
              <TextBlock x:Name="WorkLabel" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
              <ProgressBar x:Name="WorkBar" Height="8" Margin="0,8,0,0" Foreground="{Accent}" Background="{Band}" BorderThickness="0"/>
            </StackPanel>
          </DockPanel>
        </Border>
        <Border Style="{StaticResource Card}" Padding="8">
          <Grid>
            <StackPanel x:Name="EmptyPanel" Margin="12,10" Visibility="Collapsed">
              <TextBlock x:Name="TxtEmpty" Foreground="{Soft}" TextWrapping="Wrap"/>
              <StackPanel x:Name="EmptyButtons" Orientation="Horizontal" Margin="0,14,0,0">
                <Button x:Name="BtnEmptyAdd" Content="Add a jigsaw" Style="{StaticResource Accent}"/>
                <Button x:Name="BtnEmptyImport" Content="Import a list..."/>
              </StackPanel>
            </StackPanel>
            <ListBox x:Name="LstJigsaws" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                     VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling" VirtualizingPanel.ScrollUnit="Pixel"/>
          </Grid>
        </Border>
      </DockPanel>

      <!-- Details -->
      <Border Grid.Column="2" Style="{StaticResource Card}">
        <Grid Margin="16,14">
          <TextBlock x:Name="TxtPick" Text="Pick a jigsaw to see it, tick it off as done, lend it out or change it." Foreground="{Soft}" TextWrapping="Wrap"/>
          <ScrollViewer x:Name="DetailPanel" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
            <StackPanel Margin="0,0,6,0">
              <Border CornerRadius="8" Background="{Band}" Height="270" ClipToBounds="True">
                <Grid>
                  <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center">
                    <TextBlock Text="&#xE8B9;" FontFamily="Segoe MDL2 Assets" FontSize="44" Foreground="{Soft}" Opacity="0.6" HorizontalAlignment="Center"/>
                    <TextBlock Text="No picture: Edit... adds one" Foreground="{Soft}" FontSize="12" Margin="0,8,0,0"/>
                  </StackPanel>
                  <Image x:Name="ImgBig" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
                </Grid>
              </Border>
              <TextBlock x:Name="DtName" FontSize="18" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,12,0,0"/>
              <TextBlock x:Name="DtStatus" FontWeight="SemiBold" Margin="0,4,0,0" TextWrapping="Wrap"/>
              <TextBlock x:Name="DtFacts" Foreground="{Soft}" TextWrapping="Wrap" LineHeight="20" Margin="0,6,0,0"/>
              <WrapPanel Margin="0,14,0,0">
                <Button x:Name="BtnDone" Style="{StaticResource Accent}" Margin="0,0,6,6"/>
                <Button x:Name="BtnLend" Margin="0,0,6,6"/>
                <Button x:Name="BtnGotIt" Content="Got it" Margin="0,0,6,6" ToolTip="Move it from the wish list into the collection"/>
              </WrapPanel>
              <WrapPanel>
                <Button x:Name="BtnEdit" Content="Edit..." Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Change its details or picture (Enter)"/>
                <Button x:Name="BtnRemove" Content="Remove" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Take it out of the catalogue"/>
              </WrapPanel>
            </StackPanel>
          </ScrollViewer>
        </Grid>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

function Test-InTab([JcCore.Jigsaw]$J, [string]$Tab) {
    switch ($Tab) {
        'Mine' { return -not $J.Wanted }
        'Todo' { return -not $J.Wanted -and -not $J.Done }
        'Done' { return -not $J.Wanted -and $J.Done }
        'Lent' { return $J.Lent -and -not $J.Wanted }
        'Wish' { return $J.Wanted }
        default { return $true }
    }
}

function Update-Tabs {
    $ui = $script:UI
    $all = @($script:Jigsaws)
    $tabs = foreach ($t in @(@('Mine', 'My jigsaws'), @('Todo', 'Not done yet'), @('Done', 'Done'), @('Lent', 'Lent out'), @('Wish', 'Wish list'), @('All', 'All'))) {
        [pscustomobject]@{ Key = $t[0]; Name = $t[1]; Count = @($all | Where-Object { Test-InTab $_ $t[0] }).Count }
    }
    $script:TabsLoading = $true
    $ui.LstTabs.ItemsSource = @($tabs)
    $ui.LstTabs.SelectedItem = @($tabs | Where-Object { $_.Key -eq $script:Tab })[0]
    $script:TabsLoading = $false
}

function Update-Makers {
    $ui = $script:UI
    $keep = [string]$ui.CmbMaker.SelectedItem
    $script:MakersLoading = $true
    $ui.CmbMaker.Items.Clear()
    [void]$ui.CmbMaker.Items.Add('All makers')
    foreach ($m in (Get-KnownValue 'Maker')) { [void]$ui.CmbMaker.Items.Add($m) }
    $ui.CmbMaker.SelectedItem = if ($keep -and $ui.CmbMaker.Items.Contains($keep)) { $keep } else { 'All makers' }
    $script:MakersLoading = $false
}

function Show-Jigsaws {
    $ui = $script:UI
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Jigsaws)
    $view.SortDescriptions.Clear()
    switch ($ui.CmbSort.SelectedIndex) {
        1 { $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Maker', 'Ascending')) }
        2 { $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'PiecesNumber', 'Ascending')) }
        3 { $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'SortDone', 'Descending')) }
        4 { $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Added', 'Descending')) }
    }
    $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Name', 'Ascending'))
    $view.Refresh()
    $all = @($script:Jigsaws)
    $mine = @($all | Where-Object { -not $_.Wanted })
    $shown = @($view).Count
    $parts = @("$($mine.Count) jigsaw$(if ($mine.Count -ne 1) { 's' })")
    $done = @($mine | Where-Object { $_.Done }).Count; if ($mine.Count) { $parts += "$done done" }
    $lent = @($mine | Where-Object { $_.Lent }).Count; if ($lent) { $parts += "$lent lent out" }
    $wish = $all.Count - $mine.Count; if ($wish) { $parts += "$wish on the wish list" }
    $ui.TxtSummary.Text = $parts -join '  ·  '
    $ui.EmptyPanel.Visibility = if ($shown) { 'Collapsed' } else { 'Visible' }
    $ui.EmptyButtons.Visibility = if ($all.Count) { 'Collapsed' } else { 'Visible' }
    $ui.TxtEmpty.Text = if (-not $all.Count) { 'No jigsaws yet. Add them one at a time, or import a list you already have (an Access database, an Excel workbook or a CSV file).' }
        elseif ($ui.TxtFind.Text.Trim() -or $ui.CmbMaker.SelectedIndex -gt 0) { 'No jigsaws match. Clear empties the find box; Maker > All makers shows every maker.' }
        else { switch ($script:Tab) { 'Todo' { 'Every jigsaw is done. Time for a new one!' } 'Done' { 'None done yet: Mark as done (on the right) ticks one off.' } 'Lent' { 'Nothing lent out.' } 'Wish' { 'The wish list is empty. Add jigsaw, then tick "Not got yet", puts one on it.' } default { 'Nothing here yet.' } } }
    Update-Tabs
    Show-Detail
}

function Set-ViewMode {
    $ui = $script:UI
    $w = $script:Window
    if ($script:Settings.View -eq 'List') {
        $ui.LstJigsaws.ItemsPanel = $w.FindResource('RowPanel'); $ui.LstJigsaws.ItemTemplate = $w.FindResource('RowTemplate')
        $ui.LstJigsaws.ItemContainerStyle = $null
        $ui.BtnView.Content = 'Pictures'
    } else {
        $ui.LstJigsaws.ItemsPanel = $w.FindResource('TilePanel'); $ui.LstJigsaws.ItemTemplate = $w.FindResource('TileTemplate')
        $ui.LstJigsaws.ItemContainerStyle = $w.FindResource('TileItem')
        $ui.BtnView.Content = 'List'
    }
}

function Show-Detail {
    $ui = $script:UI
    $j = $ui.LstJigsaws.SelectedItem
    $ui.DetailPanel.Visibility = if ($j) { 'Visible' } else { 'Collapsed' }
    $ui.TxtPick.Visibility = if ($j) { 'Collapsed' } else { 'Visible' }
    if (-not $j) { return }
    $ui.ImgBig.Source = $j.Big
    $ui.DtName.Text = $j.Name
    $ui.DtStatus.Text = $j.Status
    $ui.DtStatus.Foreground = Get-Brush $(switch ($j.StatusKind) { 'Done' { 'Good' } 'Lent' { 'Warn' } 'Wish' { 'Gold' } default { 'Soft' } })
    $ui.DtFacts.Text = (@(
            $(if ($j.Maker) { "Made by: $($j.Maker)" }), $(if ($j.Pieces) { "Pieces: $($j.Pieces)" }),
            $(if ($j.Place -and -not $j.Wanted) { "Kept: $($j.Place)" }),
            $(if ($j.Done -and $j.Lent) { "Done$(if ($j.DoneOnText) { " on $($j.DoneOnText)" })" }),
            $(if ($j.Notes) { "Notes: $($j.Notes)" }),
            $(if ($j.AddedText) { "Added: $($j.AddedText)" })) | Where-Object { $_ }) -join "`n"
    $ui.BtnDone.Content = if ($j.Done) { 'Not done after all' } else { 'Mark as done' }
    $ui.BtnDone.Style = $script:Window.FindResource($(if ($j.Done) { [Windows.Controls.Button] } else { 'Accent' }))
    $ui.BtnDone.Visibility = if ($j.Wanted) { 'Collapsed' } else { 'Visible' }
    $ui.BtnLend.Content = if ($j.Lent) { 'Back home' } else { 'Lend...' }
    $ui.BtnLend.Visibility = if ($j.Wanted) { 'Collapsed' } else { 'Visible' }
    $ui.BtnGotIt.Visibility = if ($j.Wanted) { 'Visible' } else { 'Collapsed' }
}

function Update-Jigsaw([JcCore.Jigsaw]$J, [string]$Message) {
    <# After a change: save, refresh the list (it may leave the tab) and keep it picked if it's still shown. #>
    $J.Changed()
    Save-Catalogue
    Update-Makers
    Show-Jigsaws
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Jigsaws)
    if (@($view) -contains $J) { $script:UI.LstJigsaws.SelectedItem = $J; $script:UI.LstJigsaws.ScrollIntoView($J) }
    Show-Detail
    if ($Message) { Set-Status $Message 'Good' }
}

function Switch-Done {
    $j = $script:UI.LstJigsaws.SelectedItem
    if (-not $j) { return }
    if ($j.Done) { $j.Done = $false; $j.DoneOn = ''; Update-Jigsaw $j "$($j.Name): not done." }
    else { $j.Done = $true; $j.DoneOn = (Get-Date).ToString('yyyy-MM-dd'); Update-Jigsaw $j "$($j.Name): done. Well done!" }
}

function Switch-Lent {
    $j = $script:UI.LstJigsaws.SelectedItem
    if (-not $j) { return }
    if ($j.Lent) { $j.Lent = $false; $j.LentTo = ''; Update-Jigsaw $j "$($j.Name) is back home."; return }
    $who = Read-AppText "Who is $($j.Name) going to? (You can leave it empty.)" 'Lend' '' 'Lend it'
    if ($null -eq $who) { return }
    $j.Lent = $true; $j.LentTo = $who.Trim()
    Update-Jigsaw $j "$($j.Name): $($j.Status.ToLowerInvariant())."
}

function Set-GotIt {
    $j = $script:UI.LstJigsaws.SelectedItem
    if (-not $j) { return }
    $j.Wanted = $false
    if (-not $j.Place) { $j.Place = (Get-CommonPlace) }
    Update-Jigsaw $j "$($j.Name) is in the collection now."
}

function Add-Jigsaw {
    $new = Show-EditJigsaw -Wanted:($script:Tab -eq 'Wish')
    if (-not $new) { return }
    $script:Jigsaws.Add($new)
    if (-not (Test-InTab $new $script:Tab)) { $script:Tab = if ($new.Wanted) { 'Wish' } else { 'Mine' } }
    Update-Jigsaw $new "Added $($new.Name)."
}

function Edit-Jigsaw {
    $j = $script:UI.LstJigsaws.SelectedItem
    if (-not $j) { return }
    $saved = Show-EditJigsaw $j
    if ($saved) { Update-Jigsaw $saved "Saved $($saved.Name)." }
}

function Remove-Jigsaw {
    $j = $script:UI.LstJigsaws.SelectedItem
    if (-not $j) { return }
    if (-not (Show-AppMessage "Take $($j.Name) out of the catalogue? Its picture goes too. (A backup or the previous copy, catalogue.previous.json, can bring it back.)" 'Remove' 'Remove' 'Cancel')) { return }
    $pic = $j.Picture
    [void]$script:Jigsaws.Remove($j)
    Remove-PictureFile $pic
    Save-Catalogue; Update-Makers; Show-Jigsaws
    Set-Status "Removed $($j.Name)."
}

function Select-RandomJigsaw {
    $pool = @($script:Jigsaws | Where-Object { -not $_.Wanted -and -not $_.Done -and -not $_.Lent })
    if (-not $pool.Count) { [void](Show-AppMessage 'There are no jigsaws left that you haven''t done (and haven''t lent out).' 'Pick one for me'); return }
    $j = $pool[(Get-Random -Maximum $pool.Count)]
    $script:Tab = 'Todo'
    $script:UI.TxtFind.Text = ''; $script:UI.CmbMaker.SelectedIndex = 0
    Show-Jigsaws
    $script:UI.LstJigsaws.SelectedItem = $j; $script:UI.LstJigsaws.ScrollIntoView($j)
    Set-Status "How about $($j.Name)$(if ($j.Maker) { " by $($j.Maker)" })?" 'Good'
}

function Show-MenuOn([Windows.Controls.Button]$Button, [object[]]$Items) {
    <# A small menu under a button: pairs of 'Text', { action }. #>
    $menu = New-Object Windows.Controls.ContextMenu
    $menu.Resources = New-MenuResource $Button
    for ($i = 0; $i -lt $Items.Count; $i += 2) {
        $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $Items[$i]; $mi.Tag = $Items[$i + 1]
        $mi.Add_Click({ $a = $this.Tag; Invoke-Safely { & $a } })
        [void]$menu.Items.Add($mi)
    }
    $menu.PlacementTarget = $Button; $menu.Placement = 'Bottom'
    $menu.IsOpen = $true
}
#endregion SCREEN

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
foreach ($v in 'MessageXaml', 'AboutXaml') { Set-Variable -Scope Script -Name $v -Value ((Get-Variable -Scope Script -Name $v).Value.Replace('STYLES', $script:Styles)) }
try {
    $window = New-XamlWindow $mainXaml.Replace('STYLES', $script:Styles)
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, [Math]::Max(1280, $area.Width * 0.74))
    $window.Height = [Math]::Min($area.Height, [Math]::Max(800, $area.Height * 0.8))
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        if ($wd -ge 900 -and $ht -ge 500 -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    $icon = Get-AssetImage 'Jigsaw-Catalogue.ico'
    if ($icon) { $window.Icon = $icon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'TxtSummary', 'BtnPick', 'BtnImport', 'BtnExport', 'BtnBackup', 'BtnAdd', 'BtnLook', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'LstTabs', 'CmbMaker', 'CmbSort', 'BtnView',
                   'BtnClearFind', 'TxtFind', 'TxtFindHint', 'WorkPanel', 'BtnStopWork', 'WorkLabel', 'WorkBar', 'EmptyPanel', 'TxtEmpty', 'EmptyButtons', 'BtnEmptyAdd', 'BtnEmptyImport',
                   'LstJigsaws', 'TxtPick', 'DetailPanel', 'ImgBig', 'DtName', 'DtStatus', 'DtFacts', 'BtnDone', 'BtnLend', 'BtnGotIt', 'BtnEdit', 'BtnRemove') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Jigsaw-Catalogue.png'

    $script:PicTimer = New-Object Windows.Threading.DispatcherTimer
    $script:PicTimer.Interval = [TimeSpan]::FromMilliseconds(30); $script:PicTimer.Add_Tick({ Invoke-Safely { Update-PictureJob } })

    $sort = 0; [void][int]::TryParse($script:Settings.Sort, [ref]$sort)
    $ui.CmbSort.SelectedIndex = [Math]::Max(0, [Math]::Min(4, $sort))
    Set-ViewMode
    $ui.LstJigsaws.ItemsSource = $script:Jigsaws
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Jigsaws)
    $view.Filter = [Predicate[object]]{
        param($j)
        if (-not (Test-InTab $j $script:Tab)) { return $false }
        if ($script:UI.CmbMaker.SelectedIndex -gt 0 -and $j.Maker -ne [string]$script:UI.CmbMaker.SelectedItem) { return $false }
        $q = $script:UI.TxtFind.Text.Trim().ToLowerInvariant()
        if (-not $q) { return $true }
        $all = $j.SearchText
        foreach ($w in ($q -split '\s+')) { if (-not $all.Contains($w)) { return $false } }
        return $true
    }

    $setLook = { $ui.BtnLook.Content = switch ($script:Settings.Look) { 'Dark' { 'Look: Dark' } 'System' { 'Look: Auto' } default { 'Look: Light' } } }
    & $setLook
    $ui.BtnLook.ToolTip = 'Light, dark, or the same as Windows. Used the next time the app starts.'
    $ui.BtnLook.Add_Click({
            $script:Settings.Look = switch ($script:Settings.Look) { 'Light' { 'Dark' } 'Dark' { 'System' } default { 'Light' } }
            Save-AppSetting; & $setLook
            Set-Status 'Look saved. It is used the next time the app starts.'
        })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })
    $ui.BtnAdd.Add_Click({ Invoke-Safely { Add-Jigsaw } })
    $ui.BtnEmptyAdd.Add_Click({ Invoke-Safely { Add-Jigsaw } })
    $ui.BtnImport.Add_Click({ Invoke-Safely { Start-Import } })
    $ui.BtnEmptyImport.Add_Click({ Invoke-Safely { Start-Import } })
    $ui.BtnPick.Add_Click({ Invoke-Safely { Select-RandomJigsaw } })
    $ui.BtnExport.Add_Click({ Show-MenuOn $ui.BtnExport @('Spreadsheet (CSV, opens in Excel)...', { Export-JigsawCsv }, 'Web page with pictures, to print or send...', { Export-JigsawHtml }) })
    $ui.BtnBackup.Add_Click({ Show-MenuOn $ui.BtnBackup @('Save a backup (zip)...', { Save-Backup }, 'Restore a backup...', { Restore-Backup }) })
    $ui.BtnView.Add_Click({
            $script:Settings.View = if ($script:Settings.View -eq 'List') { 'Pictures' } else { 'List' }
            Save-AppSetting; Set-ViewMode
            if ($ui.LstJigsaws.SelectedItem) { $ui.LstJigsaws.ScrollIntoView($ui.LstJigsaws.SelectedItem) }
        })
    $ui.LstTabs.Add_SelectionChanged({ if ($script:TabsLoading -or -not $ui.LstTabs.SelectedItem) { return }; $script:Tab = $ui.LstTabs.SelectedItem.Key; Invoke-Safely { Show-Jigsaws } })
    $ui.CmbSort.Add_SelectionChanged({ if ($script:UI) { $script:Settings.Sort = [string]$ui.CmbSort.SelectedIndex; Invoke-Safely { Show-Jigsaws } } })
    $ui.CmbMaker.Add_SelectionChanged({ if (-not $script:MakersLoading) { Invoke-Safely { Show-Jigsaws } } })
    $ui.BtnClearFind.Add_Click({ $ui.TxtFind.Text = ''; $ui.TxtFind.Focus() | Out-Null })
    $ui.TxtFind.Add_TextChanged({ $ui.BtnClearFind.IsEnabled = [bool]$ui.TxtFind.Text; $ui.TxtFindHint.Visibility = if ($ui.TxtFind.Text) { 'Collapsed' } else { 'Visible' }; Invoke-Safely { Show-Jigsaws } })
    $ui.LstJigsaws.Add_SelectionChanged({ Invoke-Safely { Show-Detail } })
    $ui.LstJigsaws.Add_MouseDoubleClick({ Invoke-Safely { Edit-Jigsaw } })
    $ui.LstJigsaws.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { $e.Handled = $true; Invoke-Safely { Edit-Jigsaw } } })
    $ui.BtnDone.Add_Click({ Invoke-Safely { Switch-Done } })
    $ui.BtnLend.Add_Click({ Invoke-Safely { Switch-Lent } })
    $ui.BtnGotIt.Add_Click({ Invoke-Safely { Set-GotIt } })
    $ui.BtnEdit.Add_Click({ Invoke-Safely { Edit-Jigsaw } })
    $ui.BtnRemove.Add_Click({ Invoke-Safely { Remove-Jigsaw } })
    $ui.BtnStopWork.Add_Click({ if ($script:PicJob) { $script:PicJob.Stop = $true; $ui.WorkLabel.Text = 'Stopping...' } })
    $window.Add_PreviewKeyDown({
            param($s, $e)
            $ctrl = [Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control
            if ($ctrl -and $e.Key -eq 'N') { $e.Handled = $true; Invoke-Safely { Add-Jigsaw } }
            elseif ($ctrl -and $e.Key -eq 'F') { $e.Handled = $true; $ui.TxtFind.Focus() | Out-Null; $ui.TxtFind.SelectAll() }
            elseif ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help }
        })

    $window.Add_ContentRendered({ Invoke-Safely { Read-Catalogue; Update-Makers; Show-Jigsaws } })
    $window.Add_Closing({
            if ($script:PicJob) { $script:PicJob.Stop = $true; Update-PictureJob }
            $b = $window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            Save-AppSetting
        })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}

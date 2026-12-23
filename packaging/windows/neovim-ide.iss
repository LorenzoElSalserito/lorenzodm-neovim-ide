; The installer for Windows, made with Inno Setup. It needs no administrator: the program goes in the folder of the user.
; packaging/build.py gives the values: Version, App (the program folder), Output and Icon.
[Setup]
AppId={{6F0B5C57-7C1E-4B0E-9C1D-3D0A5B7F2E41}
AppName=Neovim IDE
AppVersion={#Version}
AppVerName=Neovim IDE {#Version}
AppPublisher=Lorenzo DM
AppPublisherURL=https://github.com/LorenzoElSalserito/lorenzodm-neovim-ide
VersionInfoVersion={#Version}
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
DefaultDirName={autopf}\Neovim IDE
DefaultGroupName=Neovim IDE
DisableProgramGroupPage=yes
LicenseFile={#App}\licenses\neovim-ide.md
OutputDir={#Output}
OutputBaseFilename=neovim-ide_{#Version}_windows-x64-setup
SetupIconFile={#Icon}
UninstallDisplayIcon={app}\neovim-ide.exe
UninstallDisplayName=Neovim IDE
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: desktopicon; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked
Name: openfolder; Description: "Add ""Open with Neovim IDE"" to the menu of folders"

[InstallDelete]
; An update must not leave files of the old version behind.
Type: filesandordirs; Name: "{app}\config"
Type: filesandordirs; Name: "{app}\plugins"
Type: filesandordirs; Name: "{app}\site"
Type: filesandordirs; Name: "{app}\nvim"

[Files]
Source: "{#App}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#App}\fonts\JetBrainsMonoNerdFont-Regular.ttf"; DestDir: "{autofonts}"; FontInstall: "JetBrainsMono Nerd Font"; Flags: onlyifdoesntexist uninsneveruninstall
Source: "{#App}\fonts\JetBrainsMonoNerdFont-Bold.ttf"; DestDir: "{autofonts}"; FontInstall: "JetBrainsMono Nerd Font Bold"; Flags: onlyifdoesntexist uninsneveruninstall
Source: "{#App}\fonts\JetBrainsMonoNerdFont-Italic.ttf"; DestDir: "{autofonts}"; FontInstall: "JetBrainsMono Nerd Font Italic"; Flags: onlyifdoesntexist uninsneveruninstall
Source: "{#App}\fonts\JetBrainsMonoNerdFont-BoldItalic.ttf"; DestDir: "{autofonts}"; FontInstall: "JetBrainsMono Nerd Font Bold Italic"; Flags: onlyifdoesntexist uninsneveruninstall

[Icons]
Name: "{group}\Neovim IDE"; Filename: "{app}\neovim-ide.exe"
Name: "{autodesktop}\Neovim IDE"; Filename: "{app}\neovim-ide.exe"; Tasks: desktopicon

[Registry]
Root: HKA; Subkey: "Software\Classes\Directory\shell\NeovimIDE"; ValueType: string; ValueData: "Open with Neovim IDE"; Flags: uninsdeletekey; Tasks: openfolder
Root: HKA; Subkey: "Software\Classes\Directory\shell\NeovimIDE"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\neovim-ide.exe"; Tasks: openfolder
Root: HKA; Subkey: "Software\Classes\Directory\shell\NeovimIDE\command"; ValueType: string; ValueData: """{app}\neovim-ide.exe"" ""%1"""; Tasks: openfolder

[Run]
Filename: "{app}\neovim-ide.exe"; Description: "{cm:LaunchProgram,Neovim IDE}"; Flags: nowait postinstall skipifsilent

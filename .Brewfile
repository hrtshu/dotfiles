profile = ENV["HOMEBREW_HRTSHU_ENV_TYPE"]

unless %w[work personal].include?(profile)
  raise "HOMEBREW_HRTSHU_ENV_TYPE must be work or personal"
end

tap "domt4/autoupdate"
tap "hrtshu/tap"
tap "teamookla/speedtest"
tap "bufbuild/buf"

# Common
brew "bash"
brew "bash-completion"
brew "binutils"
brew "curl"
brew "coreutils"
brew "diffutils"
brew "direnv"
brew "displayplacer"
brew "dos2unix"
brew "fdupes"
brew "ffmpeg"
brew "findutils"
brew "gcc"
brew "gh"
brew "git"
brew "gnu-sed"
brew "gnu-tar"
brew "gnu-time"
brew "gnu-which"
brew "gnu-getopt"
brew "grep"
brew "iproute2mac"
brew "jq"
brew "lsof"
brew "make"
brew "openssh"
brew "openssl"
brew "readline" # pythonのビルドに必要
brew "xz" # pythonのビルドに必要
brew "zlib" # pythonのビルドに必要
brew "p7zip"
brew "python"
brew "ruby" # 一応入れるが基本はmiseのものを使う
brew "terminal-notifier"
brew "tig"
brew "tmux"
brew "tree"
brew "unar"
brew "unzip"
brew "vim"
brew "watch"
brew "wget"
brew "whois"
brew "mise"
brew "teamookla/speedtest/speedtest"
brew "rsync"
brew "pv"
brew "ipcalc"
brew "nmap"
brew "socat"
brew "sqlite"
brew "mas"
brew "hrtshu/tap/window-placer"
brew "hrtshu/tap/chrome-tabbar-shortcut"
brew "zenity"

mas "Speedtest by Ookla", id: 1153157709
mas "AS Timer", id: 512464723
mas "Battery Monitor: Health, Info", id: 836505650
mas "iMovie", id: 408981434
mas "Numbers", id: 409203825
mas "Keynote", id: 409183694
mas "Pages", id: 409201541
mas "Xcode", id: 497799835
mas "Magnet", id: 441258766
mas "KeePassium", id: 1435127111
mas "The Unarchiver", id: 425424353
mas "LINE", id: 539883307

# Common optional tools
brew "exiftool"
brew "gnupg"
brew "gnutls"
brew "swift-format"

# Work
if profile == "work"
  tap "datadog-labs/pack"
  brew "awscli"
  brew "bufbuild/buf/buf"
  brew "datadog-labs/pack/pup"
  brew "kubectx"
  brew "kubernetes-cli"
  brew "kustomize"
  brew "mysql-client"

  cask "slack"
  cask "windows-app"
  cask "altair-graphql-client"
  cask "mysqlworkbench"
  cask "claude"
  cask "claude-code"
  cask "gcloud-cli"
end

# Personal
if profile == "personal"
  brew "e2fsprogs"
  brew "usbutils"
  brew "gptfdisk"
  brew "iperf3"
  brew "smartmontools"
  brew "tor"
  brew "yt-dlp"
  brew "mtr"
  brew "nload"
  brew "doggo"

  cask "hhkb-studio"
  cask "popclip"
  cask "google-drive"
  cask "onedrive"
  cask "keepassxc"
  cask "wireshark-app"
  cask "cursor"
  cask "tailscale-app"
  cask "cloudflare-warp"
  cask "focus-sidebar"
end

# Shared GUI apps
cask "maccy"
cask "monitorcontrol"
cask "google-chrome"
cask "alfred"
cask "visual-studio-code"
cask "postman"
cask "orbstack"
cask "notion"
cask "soundsource"

# Disabled
# brew "docker" # caskのDockerと競合するのでcaskのものを使う
# brew "docker-completion"
# cask "docker"
# cask "android-studio"
# cask "microsoft-excel"
# cask "microsoft-word"
# cask "microsoft-powerpoint"
# cask "microsoft-edge"

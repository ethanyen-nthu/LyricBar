cask "lyricbar" do
  version "0.7.53"
  sha256 "4d9b816dd17360af9067e08ef16fbe92cff0456c64d265d62a94885f563e4ca8"

  url "https://github.com/ethanyen-nthu/LyricBar/releases/download/v#{version}/LyricBar-#{version}.zip"
  name "LyricBar"
  desc "Synced lyrics for Spotify and Apple Music, floating on your Mac"
  homepage "https://github.com/ethanyen-nthu/LyricBar"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: ">= :ventura"

  app "LyricBar.app"

  zap trash: [
    "~/Library/Caches/LyricBar",
    "~/Library/Preferences/io.github.ethanyen-nthu.LyricBar.plist",
  ]
end

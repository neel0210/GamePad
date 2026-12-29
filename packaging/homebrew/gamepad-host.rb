cask "gamepad-host" do
  version :latest
  sha256 :no_check

  url "https://github.com/neel0210/GamePad/releases/latest/download/GamePadHost.dmg"
  name "GamePad Host"
  desc "Encrypted Wi-Fi & USB gamepad, keyboard, and mouse host for iOS, iPadOS, and Android"
  homepage "https://gamepad-remote.pages.dev/"

  depends_on macos: ">= :ventura"

  app "GamePadHost.app"

  zap trash: [
    "~/Library/Preferences/com.gamepad.host.plist",
    "~/Library/Application Support/GamePadHost",
    "~/Library/Application Support/GamePad",
  ]
end

# Homebrew Cask template for VoltScope.
# To publish: create a repository `AngusAY/homebrew-tap` with this file at `Casks/voltscope.rb`,
# update `version` and `sha256` from `dist/SHA256SUMS.txt` on each release, then install with:
#   brew tap angusay/tap
#   brew install --cask --no-quarantine voltscope

cask "voltscope" do
  version "1.1.3"
  sha256 :no_check # Replace with SHA-256 of VoltScope-#{version}-universal.dmg from SHA256SUMS.txt

  url "https://github.com/AngusAY/VoltScope/releases/download/v#{version}/VoltScope-#{version}-universal.dmg"
  name "VoltScope"
  desc "Native macOS precision bench instrument for USB-PD chargers, cables, battery cells, and SMC power telemetry"
  homepage "https://voltscope.angusay.org/"

  depends_on macos: ">= :sonoma"

  app "VoltScope.app"
  binary "#{appdir}/VoltScope.app/Contents/Helpers/voltscope-cli"

  zap trash: [
    "~/Library/Application Support/VoltScope",
    "~/Library/Preferences/com.voltscope.app.plist",
  ]
end

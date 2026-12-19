# With the Command Line Tools alone, SDK 27 cannot build SwiftUI: @State became a macro whose plugin ships only with Xcode.
# So use SDK 26.5 when it is there; with Xcode the normal SDK is fine.
if [ -z "${SDKROOT:-}" ] && [ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]; then
  export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi

# BitMonero

BitMonero exposes offline wallet creation, opening, recovery, and address
validation to Swift. It can also prepare a signed transfer for peer delivery
without broadcasting it; a separate explicit submit call broadcasts an
imported signed transaction. The iOS app links the local package. Wallet access
requires the generated native framework.

The app stores the wallet's random file password in a device-only,
when-unlocked Keychain item. Wallet files are stored in a protected Application
Support directory excluded from backups. The recovery phrase is read from
the wallet when requested for backup. Recovery requires an empty wallet store
and takes the restore height supplied by the caller.

## iOS build

Install full Xcode with the iOS device and simulator SDKs, plus CMake, Ninja,
and Autoconf. Build from the repository root:

```sh
localPackages/BitMonero/build-apple.sh ios
```

The script checks out Monero `v0.18.5.4` at
`85f036ba7019cd36f08e8a38a27c37ea7b522618` and fetches its pinned submodules.
It applies the Apple compatibility patch and uses Monero's source hashes for
its static dependencies. The patch pins Boost 1.89.0 for current Apple
compilers. The build generates `Frameworks/BitMoneroNative.xcframework` with
arm64 device and simulator slices. It includes an x86_64 simulator slice when
the selected SDK can link that architecture. The script reports each framework
binary's SHA-256. Use the same Xcode and build-tool versions when comparing hashes.

Rebuild the framework after changes to the native bridge. Reopen the Xcode
project or resolve its packages after generating the framework.
To run the package's linked smoke test, replace the simulator name
with an installed device and use:

```sh
cd localPackages/BitMonero
xcodebuild -scheme BitMonero -destination 'platform=iOS Simulator,name=iPhone 17' \
    TEST_RUNNER_BITMONERO_REQUIRE_NATIVE=1 test
```

The tests check the linked version, testnet address validation, wallet
creation and recovery, and local file cleanup. The application scheme is `bitchat (iOS)`.

## macOS smoke build

The host-only build uses Homebrew's `cmake`, `ninja`, `boost`, `openssl@3`,
`libsodium`, `zeromq`, and `unbound` to compile and exercise the same bridge.
It does not produce the iOS artifact.

```sh
localPackages/BitMonero/build-apple.sh macos
```

Monero is distributed under the BSD 3-Clause license. Preserve the upstream
and bundled dependency notices when distributing the generated framework.
[Monero source and license](https://github.com/monero-project/monero/tree/v0.18.5.4)

# Wonderkid Connector

The public source snapshot includes all 377 reviewed project inputs. [SOURCE-MANIFEST.json](SOURCE-MANIFEST.json) records their sizes and SHA-256 digests.

To play matches on [Wonderkid](https://wonderkid.life), download `WonderkidSetup.exe` from the [official releases page](https://github.com/wonderkid-life/wonderkid-connector/releases). Install SmokePatch Football Life 27 separately and apply Update 1.2 (27.1.2). Browser simulation works without installing either program. This repository contains only the Connector.

## Source-available terms

You may inspect, build, modify and run Wonderkid-authored Connector code for personal use. You may maintain a source fork in the official repository's GitHub fork network and submit contributions. All other redistribution and any sale of the original or modified Connector require prior written permission from the copyright holder. See [LICENSE.txt](LICENSE.txt) for the full terms. Third-party components retain their own licenses and notices.

## Windows executables built from this repository

| File inside Setup | What it does | Source |
| --- | --- | --- |
| `Wonderkid Connector.exe` | Starts the local Connector service and opens its interface. | [Launcher source](installer/WonderkidConnector.cs) |
| `runtime/WonderkidSessionHelper.exe` | Encrypts and decrypts the saved device connection for the current Windows user with Windows DPAPI. | [Session helper source](installer/WonderkidCredential.cs) |

### Build and check the executables

Use 64-bit Windows with .NET Framework 4.8 and PowerShell 5.1 or later. Check out the release tag you want to verify. From the repository root, run the following command.

```powershell
.\tools\connector\Build-ConnectorExecutables.ps1 -OutputRoot .\out\connector-executables
```

The [build script](tools/connector/Build-ConnectorExecutables.ps1) downloads the pinned Microsoft C# compiler and .NET Framework reference assemblies from NuGet and verifies their SHA-256 digests. It builds the two unsigned executables and prints their SHA-256 digests. The source files, embedded launcher resources and pinned tools for a given tag determine the output bytes. This check runs independently of Football Life, Node.js and Inno Setup. Choose a new output directory each time.

Compare both digests with the corresponding entries in `SHA256SUMS.txt` on the [releases page](https://github.com/wonderkid-life/wonderkid-connector/releases). Before opening the installer, run `Get-FileHash .\WonderkidSetup.exe -Algorithm SHA256` and compare its result with the installer entry in the same file.

Reproducibility covers only the two unsigned executables above. The installer has a separate digest. When running directly from a source checkout without the bundled helper, [the credential store](src/connector/credentials.mjs) can compile a local DPAPI helper with the Windows compiler. That fallback build is outside this two-file check.

## Build a personal installer

On 64-bit Windows with .NET Framework 4.8 and PowerShell 5.1 or later, run these commands from the root of a fresh checkout.

```powershell
.\tools\connector\prepare-toolchain.ps1
.\tools\connector\build-installer.ps1 -BuildName local-build
```

The first command prepares and verifies the pinned build dependencies. See [the input lock](installer/distribution-inputs.lock.json) for the reviewed tools and files. The second command writes `artifacts/connector/local-build/WonderkidSetup.exe` without an official release ID. Use a new `BuildName` for each build.

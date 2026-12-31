# Keyboard Fingerprint for Mac

Notices when someone else types on your unlocked Mac, and locks the screen. Also when they know your password.
Free, not for profit, no account, no server. The app never opens a network connection.

![Home screen with example data](docs/home.png)

This is an early version. The models and the app logic are tested, but the lock has not been tried on many real Macs yet.

## Install

There is no ready download yet, you build it from this code. That takes a few minutes. You need macOS 14 or newer and
Apple's free Command Line Tools (`xcode-select --install`).

### Let your agent install it

Paste this into Claude Code or another coding agent:

```text
Install Keyboard Fingerprint on this Mac from its source code: https://github.com/janffahlbusch/keyboard-fingerprint

1. Read the README. Then check the code: does it send anything over the internet, and what does it save? Tell me in a few sentences and wait for my OK.
2. Check that I have macOS 14 or newer and Apple's Command Line Tools. If the tools are missing, tell me how to get them.
3. Clone the repo, run scripts/package.sh --here and copy "dist/Keyboard Fingerprint.app" to /Applications. If an older version is there, ask me before you replace it.
4. Open the app. I will do the setup, permissions and Touch ID myself.

Do not turn off any macOS security settings.
```

### Or do it yourself

```bash
git clone https://github.com/janffahlbusch/keyboard-fingerprint.git
cd keyboard-fingerprint
scripts/package.sh --here
cp -R "dist/Keyboard Fingerprint.app" /Applications/
open "/Applications/Keyboard Fingerprint.app"
```

The setup asks for Accessibility and Input Monitoring, and gives you two more ways to unlock: an auth app and a code on
paper. Keep both within reach before you see the lock screen for the first time.

**Built without a developer signature**, the background service stays off. That service keeps the key of your
recordings and restarts the app, so without it the app is easier to stop. After an update macOS may also ask for the
permissions and the keychain again.

### Remove it

Quit it from the menu bar (this asks for Touch ID), then move the app to the Trash. Your recordings are in
`~/Library/Application Support/Keyboard Fingerprint`.

## How it works

1. **Learning.** It records which keys you press and when, and how you move the pointer. Encrypted, on this Mac only.
2. **Training.** After 10 hours of typing, 5 hours of movement and 5 days you press Train. It takes under a minute.
3. **Protected.** Every 10 keys it compares the last 50 with you and with other people. Doubt adds up; at the line the
   screen is covered. Touch ID, your auth app or the paper code opens it. The Mac password does not.

Movement is recorded and shown, but does not count for the lock unless you turn that on.

Want to know more? Three guides with flow charts, no prior knowledge needed:

- [Setup and daily use](docs/setup.md): from the first start to the lock screen
- [Security](docs/security.md): what it protects against, what it cannot stop, and where everything is saved
- [How the models were trained](docs/training.md): the data, the models and how good they really are

## How good is it

Tested on people the models had never seen (BB-MAS data, general models without Buffalo data). Error is where missed
strangers and wrong alarms are equally frequent, for **one single check of 50 keys**; the app adds many checks up.

| Strangers | Little own typing | Plenty of own typing |
|---|---|---|
| Who type at your speed | 15.4% | 11.0% |
| Random | 12.3% | 9.0% |

## What it cannot do

- Someone who only clicks and never types is not noticed.
- An administrator can remove any app. Use a separate admin account for the best protection.
- It needs some typing before it knows, so a stranger can always type a little.

## Build

    swift build
    swift test                       # needs Xcode
    scripts/package.sh 0.1.0         # app for Apple and Intel Macs, and dist/KeyboardFingerprint.dmg

`KeyboardFingerprint --render <folder>` draws every screen with example data. `KF_HOME=<folder>` uses another data
folder. Test builds (`swift build` without `-c release`) let go of the lock screen after 2 minutes.

| Folder | What |
|---|---|
| `Sources/KFCapture`, `KFFeatures` | Keys and pointer to numbers |
| `Sources/KFBrain` | Models, training, decisions (own code on Apple's Accelerate) |
| `Sources/KFSecurity` | Encryption, codes, Touch ID |
| `Sources/KFGuard` | Root service: holds the key, restarts the app |
| `Sources/KeyboardFingerprint` | The app and its screens |
| `models` | The general models the app starts with |

The goals (10 h, 5 h, 5 days) are in `Goals` in `Sources/KFCore/Settings.swift`.

Data sources and credits: [DATA.md](DATA.md).

# How the app protects itself

Three guides: [Setup and daily use](setup.md) · **Security** · [How the models were trained](training.md)

## Who it is for, and who it cannot stop

The app is built against **someone at your desk who may know your Mac password**: a colleague, a flatmate, a family
member. That one assumption explains most of the design. If the password opened the lock, the app would be useless, so
**the Mac password is never accepted**.

| Person | Result |
|---|---|
| Sits down at your open Mac and types | Noticed after some typing, the screen locks |
| Also knows your Mac password | The password does not open this lock |
| Only clicks and never types | **Not noticed** |
| Has the admin password, time and knowledge | **Can remove the app**, like any other app |
| Attacks over the internet | Not what this app is for |

The best step you can take yourself: use a separate administrator account, so that your everyday password cannot remove
apps.

## Three ways to unlock

```mermaid
flowchart TD
    L["Screen locked"] --> F{"Fingerprints on this Mac<br/>still the ones you confirmed?"}
    F -- "Yes" --> T["Touch ID"]
    F -- "No" --> N["Touch ID is off"]
    L --> A["Auth app: 6 digits,<br/>new every 30 seconds"]
    L --> P["Paper code: 16 characters,<br/>works once"]
    N -. "use a code" .-> A
    T --> U(["Unlocked"])
    A --> U
    P --> U
```

**Guessing a code** does not get far. After 5 wrong codes there is a pause of 1 minute, then 2, 4, 8 and so on. The
count is saved, so restarting the app gives no new tries. An auth app code cannot be used twice. Of the paper code the
app keeps only a salted hash, which lets it check the code but not show it.

## Someone adds their own finger

With your Mac password, someone can add a fingerprint in System Settings. macOS gives apps a value that changes when the
set of fingerprints changes. The app remembers it and compares.

```mermaid
flowchart TD
    A["Someone adds a finger"] --> B["The value from macOS changes"]
    B --> C["Touch ID stops working<br/>in this app"]
    C --> D["You enter an auth app<br/>or paper code"]
    D --> E["You remove the foreign finger<br/>and confirm the rest"]
    E --> F(["Touch ID works again"])
```

The app never sees the fingerprints themselves.

## What needs proof

The rule: **making the Mac safer is free, making it less safe needs Touch ID** (or a code if Touch ID cannot be used).

| No proof | Touch ID | Touch ID and a code |
|---|---|---|
| Lock earlier | Lock later | Replace the auth app |
| End a pause | Pause, or quit the app | |
| Stop ignoring an app | Ignore an app | |
| | Add a keyboard, train, go back to old models | |
| | Delete recordings, make a new paper code | |

## Where everything is saved

```mermaid
flowchart TD
    subgraph V["Vault: small and secret"]
        K["Key for the recordings"]
        S["Settings and the line"]
        C["Auth app secret,<br/>hash of the paper code"]
        X["Is the Mac locked?"]
    end
    subgraph D["Your user folder: encrypted files"]
        R["Recordings, one file<br/>per device and day"]
        M["Your trained models"]
    end
    K -- "opens" --> R
    K -- "opens" --> M
```

- **What is recorded:** which keys you press and when, and how the pointer moves. In order, keys can show what you wrote,
  so these files are sensitive. They are deleted after 60 days. While macOS protects a password
  field, it does not pass keys on to the app.
- **Encryption:** AES-256-GCM. It also notices changes. Each file's name is part of the seal, so one file cannot be
  swapped for another.
- **Network:** the app contains no network code, so it has no server, account or email.
- **The vault** is held by a small background service that runs as root, in a folder only root can open. It answers only
  this app, and never sees your typing.

If someone deletes the vault, the recordings can no longer be opened. The app notices that the vault is missing and says
so, instead of quietly starting as if it were new.

**If you built the app yourself without a developer signature**, the background service stays off, because it could not
check that it is talking to the real app. The vault is then in your login keychain. That is weaker: someone who knows your
Mac password can delete it there, and may be able to read it.

## Someone closes the app

```mermaid
flowchart TD
    A["App is killed"] --> B["A waiting second copy<br/>takes over"]
    A --> C["The background service sees<br/>no sign of life for 15 seconds<br/>and starts it again"]
    B --> D{"Was the Mac locked?"}
    C --> D
    D -- "Yes" --> E["Lock again"]
    D -- "No" --> F["Keep protecting"]
```

Whether the Mac is locked is stored in the vault, so killing the app or restarting the Mac does not open it.

## What has not been proven yet

- The logic is covered by automated tests, but the lock has not been tried on many real Macs.
- No outside security expert has checked the code.
- A stranger can always type a little before the app is sure.

If you find a hole, please open an issue.

## Where to look in the code

| Part | File |
|---|---|
| Vault and encryption | [`Vault.swift`](../Sources/KFSecurity/Vault.swift), [`Installation.swift`](../Sources/KFSecurity/Installation.swift) |
| Codes and limits | [`Codes.swift`](../Sources/KFSecurity/Codes.swift), [`TOTP.swift`](../Sources/KFSecurity/TOTP.swift) |
| Touch ID and changed fingers | [`TouchID.swift`](../Sources/KFSecurity/TouchID.swift) |
| Background service | [`KFGuard/main.swift`](../Sources/KFGuard/main.swift) |
| Lock screen | [`Shield.swift`](../Sources/KeyboardFingerprint/Engine/Shield.swift), [`KeyFilter.swift`](../Sources/KeyboardFingerprint/Engine/KeyFilter.swift) |

Next: [How the models were trained](training.md)

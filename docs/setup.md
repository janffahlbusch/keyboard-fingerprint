# How the app works, from setup to daily use

Three guides: **Setup and daily use** · [Security](security.md) · [How the models were trained](training.md)

The app goes through three stages: you set it up once, it learns how you type, then it protects your Mac.

## 1. Setup, once

```mermaid
flowchart TD
    A["Install the background parts"] --> B["Allow Accessibility<br/>and Input Monitoring"]
    B --> C["Check that all saved<br/>fingerprints are yours"]
    C --> D["Add your auth app"]
    D --> E["Write the recovery<br/>code on paper"]
    E --> F["See the lock screen once"]
    F --> G(["Learning starts"])
```

| Step | Why |
|---|---|
| Accessibility | To block keys while the screen is locked |
| Input Monitoring | To see which keys you press and when. Usually comes with Accessibility |
| Fingerprint check | Every finger saved on this Mac can unlock it, so none may belong to someone else |
| Auth app, on your phone only | The second way in if Touch ID does not work |
| Code on paper | The last way in. It works once, then you make a new one |
| Lock screen test | So you know what it looks like before it happens for real |

**The app is missing in a settings list?** Turn on Accessibility first. While it is off, macOS can refuse Input Monitoring
without showing or listing anything. If the app is still missing, click **+** under the list and choose it from your
Applications folder.

## 2. Learning

The app records your typing and pointer movement while you work normally. **Nothing locks during this time**, so nobody
else should use the Mac until it is done.

You can train once you have 10 hours of typing, 5 hours of movement and 5 different days. The days matter because
you type differently when you are tired, in a hurry or sitting somewhere else.

## 3. Training

```mermaid
flowchart TD
    A["Record while you work"] --> B[("Encrypted recordings")]
    B --> C{"Enough hours<br/>and days?"}
    C -- "Not yet" --> A
    C -- "Yes" --> D["You press Train"]
    D --> E["Was this all you?<br/>Odd sessions are left out<br/>unless you include them"]
    E --> F["Touch ID"]
    F --> G["Train on this Mac"]
    G --> H{"At least as good<br/>as the old model?"}
    H -- "Yes, or first training" --> I["Use the new model,<br/>keep the old one as backup"]
    H -- "No" --> J["Keep the old model"]
```

The question in the middle is important: if a stranger's typing went into the training, the app would learn to accept
them.

After 5 hours of new typing the app suggests training again. What happens inside is in
[How the models were trained](training.md).

## 4. Protecting

```mermaid
flowchart TD
    A["You type"] --> B["Every 10 keys: compare the last 50<br/>with you and with other people"]
    B --> C{"Doubt over<br/>the line?"}
    C -- "No" --> A
    C -- "Yes" --> D["Cover the screen"]
    D --> E["Touch ID, auth app<br/>or paper code"]
    E --> F{"Was that you?"}
    F -- "Yes" --> G["Lock a little later<br/>from now on"]
    F -- "No" --> H["Never learn from it"]
    G --> I["Doubt starts at zero"]
    H --> I
    I --> A
```

**Doubt** is a running total. Typing that looks like yours lowers it, typing that looks like someone else raises it,
and it fades with time. One odd sentence is not enough.

An example with made-up numbers and the balanced line of 5:

| Keys typed | This check says | Doubt |
|---|---|---|
| 50 | not you, +1.2 | 1.2 |
| 60 | not you, +1.0 | 2.2 |
| 70 | you, −0.4 | 1.8 |
| 80 | not you, +1.7 | 3.5 |
| 90 | not you, +1.6 | 5.1, the screen locks |

In Settings you choose where the line is: early (4), balanced (5) or late (6.5). Each wrong alarm you report moves it up
by 0.5, to 8 at most. It comes back down slowly while there are no wrong alarms.

Movement is recorded and shown, but does not count for the lock unless you turn it on. [Why](training.md#the-movement-model).

## Special cases

| What happens | What the app does |
|---|---|
| A friend needs your Mac | Press Pause and confirm with Touch ID. Nothing is recorded or checked until the pause ends |
| Someone types on a new keyboard | Once you are protected, it locks at once. After unlocking you add the keyboard or allow it once |
| You add your own new keyboard | It has to learn your typing there first. Until it is trained, that keyboard is not protected |
| You want an app left alone | Add it to the ignored apps. Typing there is neither recorded nor checked. The same goes for games |

## Where to look in the code

| Part | File |
|---|---|
| Setup screens | [`Setup.swift`](../Sources/KeyboardFingerprint/Screens/Setup.swift) |
| Doubt and the line | [`Evidence.swift`](../Sources/KFBrain/Evidence.swift), [`Settings.swift`](../Sources/KFCore/Settings.swift) |
| Who is typing | [`Brain.swift`](../Sources/KFBrain/Brain.swift) |
| Locking, unlocking, pausing | [`Engine.swift`](../Sources/KeyboardFingerprint/Engine/Engine.swift) |

Next: [Security](security.md)

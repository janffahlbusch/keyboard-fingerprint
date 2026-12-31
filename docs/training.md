# How the models were trained

Three guides: [Setup and daily use](setup.md) · [Security](security.md) · **How the models were trained**

You need no machine learning knowledge for this page. The code that trained the general models is not in this
repository, but the numbers here are the ones that were used. The training that happens on your Mac is all in
[`Sources/KFBrain`](../Sources/KFBrain).

## The idea

Training happens twice. First, general models learn from many people **how people differ**. They come with the app. Then
your Mac learns **what is typical for you**.

```mermaid
flowchart TD
    subgraph G["Before you download it"]
        A[("Public research data")] --> B["General models:<br/>how do people differ?"]
    end
    subgraph Y["On your Mac"]
        C[("Your recordings")] --> D["Your models:<br/>what is typical for you?"]
    end
    B --> D
    D --> E["You or someone else?"]
```

This is why a few hours of your typing are enough: the general models already know what to look for.

## What the model sees

For each key it gets which key it was and four times:

```text
key 1   press ├──────── hold ────────┤ release
key 2                  press ├──── hold ────┤ release
              ├──────────────┤  press to press
```

1. **Hold:** how long the key is down
2. **Press to press** the next key
3. **Release to press** the next key. This is below zero when you press the next key before letting go of the last one
4. **Release to release**

50 keys in a row make one sample. An example with made-up times, in milliseconds:

| Key | Hold | Press to press | Release to press | Release to release |
|---|---|---|---|---|
| t | 95 | 140 | 45 | 125 |
| h | 80 | 110 | 30 | 120 |
| e | 90 | … | … | … |

## The typing models

Two models look at the same 50 keys in different ways.

### Model 1: a fingerprint of 128 numbers

It turns 50 keys into 128 numbers, like a point on a map with 128 directions. Samples from one person should land close
together, samples from different people far apart.

```mermaid
flowchart LR
    A["50 keys,<br/>4 times each"] --> B["LSTM, 2 layers<br/>reads key after key"] --> C["128 numbers"]
```

It learned this with groups of three samples: two from the same person and one from someone else. If the stranger was not
clearly further away than the person's own second sample, the model was corrected. This is called **triplet loss**.

```mermaid
flowchart TD
    A["Sample from Anna"] -- "pull together" --- B["Another one from Anna"]
    A -- "push apart" --- C["Sample from Ben"]
```

### Model 2: guessing the next key time

It reads along and predicts how long the next key will be held and how long the gap before it will be. There is one
version for the average person and one adapted to you. If **your** version predicts the typing better than the average
version, it is probably you.

### The numbers

| | Model 1 | Model 2 |
|---|---|---|
| Type | LSTM, 2 layers of 128 | GRU, 2 layers of 128 |
| Size | 229,544 parameters | 173,604 parameters |
| Data | Aalto: 166,593 people | Aalto: 30,000 of those people |
| Training | 2 hours on a Mac, 96 people × 4 sentences per step | 6,000 steps |

These are small models. Large language models have billions of parameters.

The Aalto data has 168,593 usable people. 1,000 were kept back for choosing the best version and another 1,000 for testing.
The split is **by person**: a model tested on people it already knows would look better than it is.

## The movement model

It looks at 3 seconds of pointer movement, 50 points per second: how far, how fast, how it turns and when you click. It
never gets the position on the screen. Two convolution layers and a GRU turn this into 128 numbers, again trained with
triplet loss (130,576 parameters, 30 minutes, 118 people from SapiMouse and Chao Shen). The movement was randomly turned
and scaled a little during training, so the model does not simply learn someone's pointer speed setting.

**It is much weaker than typing.** Error on people it had never seen:

| Test data | 3 seconds | 30 seconds |
|---|---|---|
| SapiMouse, 15 people | 18.8% | 10.2% |
| Boğaziçi, 19 people | 40.8% | 34.2% |

50% would be pure guessing. SapiMouse is a set task recorded in the same way as part of the training data. Boğaziçi is
everyday computer work, so it is closer to real use. This is why movement does not count for the lock unless you turn it
on.

## What happens when you press Train

```mermaid
flowchart TD
    A[("Your typing on one keyboard,<br/>oldest first")] --> B["Oldest 80%:<br/>learn from it"]
    A --> C["Newest 20%:<br/>kept aside"]
    B --> D["Your average fingerprint<br/>(model 1)"]
    B --> E["Your version of model 2:<br/>25 small steps"]
    D --> F["Test: you against<br/>other people"]
    E --> F
    C --> F
    O[("Typing of 50 people<br/>from KeyRecs")] --> F
    F --> G["How sure is a check?"]
    F --> H["Out of 100 strangers,<br/>how many are spotted?"]
```

- **Model 1 stays as it is.** Your Mac only calculates your average point on the map, and compares new typing with it and
  with the most similar of 200 other people.
- **Model 2 is adapted.** A leash holds it close to the average version, so that a little data cannot spoil it.
- **The newest typing is kept aside** because the real question is whether the model recognises you tomorrow.
- **Each keyboard gets its own model**, because you type differently on each.
- For movement, a very small network is trained on top of the general model to tell you from other people.

This takes under a minute, because the general models have already done the heavy work.

## From two models to a decision

The two scores are added up and turned into a question: *how much more likely is this typing if it is you than if it is
someone else?* The answer is one number per check. For you it lowers the doubt, against you it raises it.

A check happens every 10 keys, but looks at the last 50, so neighbouring checks share 40 keys. Each one therefore counts
only a fifth. Otherwise the same keys would be counted five times.

What happens with the doubt is in [Setup and daily use](setup.md#4-protecting).

## How good is it

Tested with BB-MAS: people the models had never seen, all typing on the same keyboard. Half of the people were
used to choose the settings, the other half to test them once. **Error** is the point where missed strangers and wrong
alarms are equally frequent.

| One check of 50 keys | Little own typing | Plenty of own typing |
|---|---|---|
| Strangers who type at your speed | 15.4% | 11.0% |
| Random strangers | 12.3% | 9.0% |

On Aalto test people, model 1 alone reached 1.5 to 3.9%, depending on how many of a person's sentences it knew. **That
number is too good to be true for this app.** In Aalto everyone used their own keyboard, so the model can partly recognise
the keyboard. A stranger at your desk uses yours. This is why the same-keyboard test counts.

Still open: everyone in BB-MAS was recorded in one session, so nobody was tested on another day. How often the app locks
you out by mistake over months has to be seen on real Macs.

## Data

| Data | Role |
|---|---|
| Aalto 136M Keystrokes | Trains the typing models |
| SapiMouse, Chao Shen | Train the movement model |
| KeyRecs | Other people's typing for the test on your Mac |
| BB-MAS, Boğaziçi | Tests |
| University at Buffalo CUBS keystroke data | Research only. No shipped model was trained on it |

The research with the Buffalo data is based on: Yan Sun, Hayreddin Ceker and Shambhu Upadhyaya, "Shared Keystroke Dataset
for Continuous Authentication", 8th IEEE International Workshop on Information Forensics and Security (WIFS), Abu Dhabi,
UAE, December 2016.

All sources and credits are in [DATA.md](../DATA.md).

## Words

| Word | Meaning |
|---|---|
| Parameter | One number inside a model that training changes |
| LSTM, GRU | Networks that read step by step and remember what came before |
| Triplet loss | Training rule: same person closer, other person further away |
| Error (EER) | Share of mistakes when both kinds of mistake are equally frequent |

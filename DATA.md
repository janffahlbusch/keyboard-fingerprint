# Data behind Keyboard Fingerprint

The app ships general models, short number summaries, and (from KeyRecs only) short windows of key timings, all from
public research data. Your own recordings stay on your Mac.

| Data | Used for | In the app |
|---|---|---|
| Aalto 136M Keystrokes: Dhakal, Feit, Kristensson, Oulasvirta. *Observations on Typing from 136 Million Keystrokes.* CHI 2018 | Training the typing models | Models, summaries of 200 people |
| KeyRecs: Dias et al. *Data in Brief*, 2023, doi:10.1016/j.dib.2023.109509 (data doi:10.5281/zenodo.7886743) | Setting how sure the app must be | Short windows of key timings (CC BY 4.0) |
| SapiMouse, Sapientia University, https://www.ms.sapientia.ro/~manyi/sapimouse/sapimouse.html | Training and testing the movement model | Model, summaries |
| Chao Shen mouse dynamics data | Training the movement model | Model |
| Boğaziçi mouse dynamics, *Data in Brief*, 2021, doi:10.1016/j.dib.2021.107094 | Testing the movement model, comparing with other people | Summaries |
| BB-MAS, Syracuse University | Testing only | Nothing |
| University at Buffalo CUBS keystroke data | **Research and testing only** | **Nothing** |

The shipped models are trained without the Buffalo data. Weights trained on it are not in this app or this folder.

The Buffalo data was used in the research behind this app. It is cited as:

> Yan Sun, Hayreddin Ceker and Shambhu Upadhyaya, "Shared Keystroke Dataset for Continuous Authentication", 8th IEEE
> International Workshop on Information Forensics and Security (WIFS), Abu Dhabi, UAE, December 2016.

The number summaries come from the people in those datasets. If you own one of them and something here is not right,
please open an issue.

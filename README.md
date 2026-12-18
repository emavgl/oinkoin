# Oinkoin - Money Tracker 

> This fork was modified on 2026-12-18 to add configurable accounting month
> exceptions and support them in monthly budgets. It is distributed under
> the GNU General Public License, version 3.

The fork's Android release is called **Mesi contabili**. Its Pro build uses a
separate Android application ID so it can be installed alongside Oinkoin Pro.
To build the APK with the pinned Flutter submodule, configure Android release
signing in `android/key.properties` and run
`submodules/flutter/bin/flutter build apk --flavor pro --release`.

<div align="center">
  <img src="https://play-lh.googleusercontent.com/LHL_KxBCAr-Ee5grPRGyudqiME6g0fAfHTP5m1TyadDIyFoRfd2vr-vAzkfuAbCJjud5=w480-h960" alt="Image" style="border-radius: 50%; width: 150px; height: 150px;"></br>

</div><br>

> **Warning:** Oinkoin is not associated with any token or cryptocurrency project.


Oinkoin Money Manager makes managing personal finances easy and secure. It is light and easy to use. You need just few taps to keep track of your expenses. Simplicity and Security are our two main drivers: Oinkoin is an offline and ad-free app.

* **Privacy Caring**
We believe you should be the only person in control of your data. Oinkoin cares about your privacy, therefore it works completely offline and without any ads! No special permissions are required.

* **Save your battery**
The app only consumes battery when you use it, no power consuming operations are performed in background.

* **Statistics**
Understandable and clean statistics and charts!

| Screenshot 1 | Screenshot 2 | Screenshot 3 | Screenshot 4 | Screenshot 5 |
| :---: | :---: | :---: | :---: | :---: |
| ![1](https://raw.githubusercontent.com/emavgl/oinkoin/master/metadata/en-US/images/phoneScreenshots/image1.png) | ![2](https://raw.githubusercontent.com/emavgl/oinkoin/master/metadata/en-US/images/phoneScreenshots/image2.png) | ![3](https://raw.githubusercontent.com/emavgl/oinkoin/master/metadata/en-US/images/phoneScreenshots/image3.png) | ![4](https://raw.githubusercontent.com/emavgl/oinkoin/master/metadata/en-US/images/phoneScreenshots/image4.png) | ![5](https://raw.githubusercontent.com/emavgl/oinkoin/master/metadata/en-US/images/phoneScreenshots/image5.png) |

## Download

Oinkoin is available for Android, Linux, and Windows.

### Oinkoin

<a href='https://play.google.com/store/apps/details?id=com.github.emavgl.piggybank&pcampaignid=pcampaignidMKT-Other-global-all-co-prtnr-py-PartBadge-Mar2515-1'><img alt='Get it on Google Play' src='https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png' width='150'></a>

### Oinkoin PRO

Oinkoin PRO is the separate app with every feature unlocked. All of those Pro
features (backup restore, extra icons and colours, custom date ranges, recurrent
records, tags, wallets, budgets, profiles, multiple currencies, PDF export and
more) are currently free for everyone and included in Oinkoin. Paid features may
be introduced again in the future. Oinkoin PRO is no longer listed on Google
Play, but it keeps receiving updates for people who already have it.

<a href='https://f-droid.org/en/packages/com.github.emavgl.piggybankpro/'><img alt='Get it on F-Droid' src='https://fdroid.gitlab.io/artwork/badge/get-it-on.png' width='150'/></a>

Oinkoin PRO is also available *for free* via [F-Droid](https://f-droid.org/en/packages/com.github.emavgl.piggybankpro/). However, F-Droid can be very slow in updating the release to the latest available versions. If want the very last version, you can manually download the APK from [Github directly](https://github.com/emavgl/oinkoin/releases). You can add Oinkoin to [Obtainium](https://github.com/ImranR98/Obtainium) which will check and install the latest version from Github release directly.

### Desktop

Oinkoin is also available for desktop as Linux packages and a Windows installer/portable version, all downloadable from the [GitHub releases page](https://github.com/emavgl/oinkoin/releases/latest).

<div align="center">
  <a href='https://github.com/emavgl/oinkoin/releases/latest'><img alt='Get it for Linux' src='https://img.shields.io/badge/Linux-DEB%20%7C%20RPM%20%7C%20AppImage-blue'></a>
  <a href='https://github.com/emavgl/oinkoin/releases/latest'><img alt='Get it for Windows' src='https://img.shields.io/badge/Windows-Installer%20%7C%20Portable-blue'></a>
</div>

## Contribution

Contributions are welcome! How can you contribute?

- Report issues/bugs: We can only fix issues that we know about. Please check the issue tracker on Github and if it doesn't already exist, report it there.
- Contribute code: Pull requests are always welcome. If you need any pointers on how to do something just let us know in the chat or in a Github discussion.
- Do you have an idea? Open an Issue on Github. I am always open to new ideas.
- Share the App with family and friends
- Translate the strings in your language (see below)

### Translation

> **Important:** The Crowdin integration is no longer available. All translation updates and new language contributions must be submitted directly via **Pull Request** on GitHub.

#### Translation Strategy
To maintain high coverage across all features, strings are translated from time to time using **AI-assisted tools**.

#### How to Contribute
We all know however that AI does not produce always the best translations. For this, community contributions are always welcome.

1. Fork the repository.
2. Edit the JSON files located in `/assets/locales/`.
3. Open a **Pull Request** with your changes.

Oinkoin is currently available in the following languages:

* **English**
* **Italian**
* **German** — thanks to [@DSiekmeier](https://github.com/DSiekmeier)
* **French** — thanks to [@nizarus](https://github.com/nizarus)
* **Arabic** — thanks to [@nizarus](https://github.com/nizarus)
* **Spanish** — thanks to [@mockballed](https://github.com/mockballed)
* **Portuguese (PT and BR)** — thanks to [@cubiquitous](https://github.com/cubiquitous)
* **Russian** — thanks to [Irina (volnairina)](https://github.com/volnairina) and [@alexk700i](https://github.com/alexk700i)
* **Chinese** — thanks to [@Chzy2018](https://github.com/chzy2018)
* **Turkish** — thanks to [@bkrucarci](https://github.com/bkrucarci)
* **Venetian** — thanks to AgGelmi
* **Croatian** — thanks to ashune
* **Polish** — thanks to [@Smuuuko](https://github.com/Smuuuko)
* **Danish** — thanks to catsnote

## Security & Scam Prevention

Oinkoin is an independent open-source project and is not affiliated with any cryptocurrency, token, or airdrop. Be cautious of anyone claiming otherwise. Quick safety tips:

- Never send money, tokens, or private keys to people claiming to represent Oinkoin.
- Verify official binaries and releases on our GitHub releases page and the Play Store.
- Do not follow unsolicited links promising giveaways; check domain names carefully.
- If you suspect fraud, report it via our GitHub issues or the platform where the scam appeared.

If you run the website locally or visit the hosted site, see the Safety & Scam Prevention page for more details.


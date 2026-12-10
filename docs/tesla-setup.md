# Setting up the Tesla source

The Tesla source reads a car's odometer for a Mileage tracker. It goes through [MyTeslaMate](https://www.myteslamate.com/api/), a pay-as-you-go proxy for Tesla's official Fleet API. You sign in with Tesla on MyTeslaMate's site, copy one API token, and paste it into Wiggle Room. There is no Tesla developer app, domain or public key to set up.

## Cost

MyTeslaMate has no subscription. You buy credits, at 500 credits for €1 plus VAT at the time of writing, and each odometer read uses about 2 credits. Wiggle Room reads once a day in the evening, and again when you open a Tesla tracker or pull to refresh it, so a typical month costs well under €1. Check [MyTeslaMate's pricing](https://www.myteslamate.com/pricing/) for current rates.

Wiggle Room never sends the wake-up command, so a sleeping car stays asleep. Two trackers on the same car share one read.

## 1. Get a MyTeslaMate API token

1. Create an account at [myteslamate.com](https://www.myteslamate.com).
2. Choose the pay-as-you-go **API** plan and buy a small amount of credits. A few euros lasts a long time.
3. Open **Get API access** in the MyTeslaMate dashboard and sign in with the Tesla account that owns the car. The sign-in happens on Tesla's own website; MyTeslaMate never sees your Tesla password.
4. Copy the API token it gives you. Treat it like a password.
5. Optionally, set a daily credit cap in the dashboard as a safety net.

MyTeslaMate's dashboard changes from time to time, so the labels may differ slightly.

## 2. Connect in Wiggle Room

1. Open **Settings → Connected Sources**, tap **+**, and choose **Tesla**. On a Mac, choose Tesla in the Add Source card and click **Set Up Tesla…**.
2. Paste the token and tap **Connect**. Wiggle Room checks it by listing the cars on your Tesla account, and saves the source only if it finds at least one.
3. Add a **Mileage** tracker, choose the Tesla source, and pick the car. The starting mileage is filled in from the car's current odometer.

The token syncs to your other devices through your private iCloud database, like a Starling token.

## What to expect

- Readings are dated by the car's own timestamp, not by when they were fetched.
- If the car is asleep and MyTeslaMate has no recent data for it, the tracker says so calmly and tries again at the next check.
- If MyTeslaMate runs out of credits or hits your daily cap, the tracker asks you to top up.
- If you renew or revoke the token in MyTeslaMate, the tracker asks for a new one. Open the source in **Settings → Connected Sources** and paste it.
- To disconnect completely, delete the source in Wiggle Room (after moving or deleting its trackers) and remove MyTeslaMate's access under your Tesla account's third-party apps.

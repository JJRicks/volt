# Volt for iPhone: set up with your NAVEE account number

Volt is an independent community project, not affiliated with, endorsed by or sponsored by NAVEE.

Your scooter already knows its owner by a key that the NAVEE app sends each time it connects. That key is your NAVEE account's number, written as six bytes. If you know the number, Volt for iPhone can make the same key from it. The scooter then accepts Volt just as it accepts the NAVEE app, and the NAVEE app keeps working.

Volt does all of this on your iPhone. It never goes online for it, never sees your NAVEE password, and reads nothing from the NAVEE app or from your phone's traffic. You read the number yourself and type it in.

## What you need

- Your iPhone, with the NAVEE app signed in to the account that owns the scooter.
- An HTTPS capture app from the App Store. These apps show your own phone's web traffic so you can look at it. Proxyman is one example; any app that shows request and response bodies works.

A capture app works through a local VPN on your iPhone and a certificate of its own that you install and trust. While it runs, it can see the traffic of every app on the phone. Use it only for these few minutes, and remove its certificate afterwards (step 7).

## Steps

1. **Install an HTTPS capture app** from the App Store and open it.
2. **Install and fully trust its certificate.** The capture app walks you through this: it installs a profile, which you then turn on under **Settings › General › About › Certificate Trust Settings**. Without full trust, it can't show the NAVEE app's responses.
3. **Start capturing** in the capture app.
4. **In the NAVEE app, sign out, then sign back in** with the account that owns your scooter.
5. **Find your account's user ID.** In the capture app, open the NAVEE app's sign-in request and look at its response. Among its fields is the account's user ID, a whole number, usually 8 digits (it looks like `12345678`, a made-up number here). That number is your account number.

   **Not the NAVEE ID.** The NAVEE app's own Settings show a 13-digit **NAVEE ID** with a Copy button (it looks like `1234567890123`, made up). That is a different number, and it isn't your account number: a key made from it is one your scooter refuses. Volt says so if you type it. Use the user ID from the sign-in response.
6. **Type it into Volt.** In Volt's setup, answer the questions (**No, this is my first time**, then **Yes, keep it**), choose **Use your NAVEE account number** on **Best ways for you** (it's the first way there), tap **Continue**, type the number, and tap **Save and continue**. Then pick your scooter on **Find your scooter**, as for a typed key.
7. **Stop capturing, and remove the capture app's certificate and profile.** Turn off full trust under **Settings › General › About › Certificate Trust Settings**, then delete the profile under **Settings › General › VPN & Device Management**. You can delete the capture app too.

## What Volt does with the number

- It takes the account's user ID from the sign-in response, usually 8 digits. The 13-digit **NAVEE ID** shown in the NAVEE app's Settings is not the account number. Volt refuses it (any number of 13 digits or more), because no account's user ID is that long and its key would never match the scooter's.
- It turns the number into the owner key, the way the NAVEE app does: the number as six bytes, highest first, with the first byte set to `88` when the number leaves it empty (every ordinary account number does). The made-up number `12345678` becomes the key `880000BC614E`.
- It keeps only the key, in the iPhone's Keychain like any owner key. The number itself isn't saved, logged, or put in backups or diagnostics. Backups record only that the key came this way (`account_id`).
- The key goes to the scooter only in the owner check, as any key does. A wrong number makes a key the scooter refuses: Volt says so, and nothing changes on the scooter. Check the number and try again.
- If Volt already has this key for the scooter you pick, it says so ("Volt already has this key for …") and connects it, without saving a second copy. If it has a different key for that scooter, it says so and saves nothing.

The number takes digits only. Spaces between groups of digits are fine; a sign, a decimal point or other characters are refused, and so is 0, a number the length of a NAVEE ID (13 digits or more), or a number too large for six bytes.

## Why the iPhone has this and Android doesn't

On Android, Volt copies the key from your phone with its own capture routes (the browser and computer helpers, or Shizuku). NAVEE's Android app also doesn't trust a certificate you install yourself (Android apps don't by default), so a capture app can't read its traffic there. The iPhone has neither of those routes, and an iPhone capture app can read the NAVEE app's sign-in, so the account number is the iPhone's way to keep the NAVEE app's key. Since 2.0.8, Android setup offers **Use your NAVEE account number** too, with the same rules, for a number you already have (for example from **My scooters** in Volt on another phone).

The other ways to get a key on the iPhone stay: type a key you have, scan a QR code from Volt on Android, or make a new owner key (that one means removing the scooter from the NAVEE app).

<!-- How to connect an Outlook / Microsoft 365 (e.g. Northfield) mailbox to Woozy Mail: the one-time app registration, sign-in, and what a university tenant may block. -->
# Outlook setup

> **Not tested against a real mailbox.** The Outlook code has only ever talked to fakes in its tests. No app registration
> existed when it was written, so the first real sign-in and fetch are the real test. A university tenant such as Northfield may
> block it outright (see the end of this page). If it does, forwarding Northfield mail to Gmail is the fallback.

Outlook support uses Microsoft Graph with the OAuth device-code flow. The app is a public client: no secret, no redirect
server, nothing to host. You register it once.

## 1. Register the app

1. Open <https://entra.microsoft.com> and sign in with an account in an Entra tenant you control. A Northfield account almost
   certainly cannot register apps in the Northfield tenant. Which personal accounts can create a tenant or register apps has
   changed over time, and this page has not checked the current rule.
2. **App registrations > New registration.**
   - Name: `Woozy Mail`.
   - Supported account types: **Accounts in any organizational directory (Multitenant)**. Northfield is a different tenant from
     yours, so a single-tenant app fails with `AADSTS50020` or `AADSTS50194`.
   - Redirect URI: leave it empty; the device-code flow does not use one. If the portal insists, add platform
     **Mobile and desktop applications** with `https://login.microsoftonline.com/common/oauth2/nativeclient`.
3. **Authentication > Advanced settings > Allow public client flows: Yes**, then Save. Without it sign-in fails with
   `AADSTS7000218`.
4. **API permissions > Add a permission > Microsoft Graph > Delegated permissions**: `offline_access`, `Mail.ReadWrite`,
   `Mail.Send`, `User.Read`. No application permissions. No client secret or certificate.

## 2. Tell Woozy Mail the client id

Copy **Application (client) ID** from the registration's Overview into `~/.woozy-mail/accounts.json`
(or `$WOOZY_MAIL_HOME/accounts.json`). Create the file if it is not there:

```json
{
  "outlook": {
    "clientID": "<the application (client) id>",
    "tenant": "organizations",
    "accounts": []
  }
}
```

`tenant` may also be `northfield.example` or the tenant's GUID. You can list the mailbox yourself
(`{"email": "z1234567@ad.northfield.example", "label": "Northfield"}`), or let the sign-in below add it.

## 3. Sign in

In the app: **Woozy Mail > Mail Accounts… > Outlook**. If accounts.json has no client id yet, the window says so and takes
one (step 2 can be skipped then); it also takes the tenant (**Work or school** = `organizations`, **Work, school or
personal** = `common`, **One organisation** = a domain). **Sign in to Outlook** shows a code and a link to
<https://microsoft.com/devicelogin>; enter the code there and sign in as the Northfield account. The window waits (Cancel
stops it), then lists the mailbox in accounts.json under the name you gave and starts reading it, with no relaunch.
The README's "Connect Outlook or Microsoft 365" has the same steps for a registration that also allows personal accounts.

From Terminal, the same sign-in still works:

```sh
swift run WoozyMail --outlook-signin z1234567@ad.northfield.example
# or, after packaging:
"dist/Woozy Mail.app/Contents/MacOS/WoozyMail" --outlook-signin z1234567@ad.northfield.example
```

The email is optional when accounts.json lists exactly one Outlook mailbox. It prints a code and
<https://microsoft.com/devicelogin> and saves the mailbox to accounts.json (label `Work`). An open Woozy Mail shows it at its
next launch or after the next change in Mail Accounts.

If accounts.json uses an alias of the mailbox, pass that address: any address the mailbox owns is accepted, and the
token is stored under the one you gave. Someone else's account is refused.

## Where the tokens live

The refresh token is stored in the login Keychain as a generic password (service `com.woozy.mail.outlook`, account =
the email). Access tokens are kept in memory only. Neither is written to a file or a log. macOS may ask to allow
Keychain access again after a rebuild, because an ad-hoc-signed build changes its signature. Remove in Mail Accounts
forgets it here; it does not revoke the token at Microsoft.

## What a university tenant may block

| What you see | What it means |
|---|---|
| "Need admin approval" page, `AADSTS65001` or `AADSTS90094` | Students may not consent to third-party apps (often only apps from verified publishers are allowed). Only Northfield IT can approve it. Fallback: forward Northfield mail to Gmail. |
| `AADSTS53003` (or `53000`, `530003`) | A Conditional Access policy blocked the sign-in. Some tenants block device-code sign-in itself, or require a managed device. This app cannot get around it. |
| `AADSTS7000218` | "Allow public client flows" is off (step 1.3). |
| `AADSTS700016` | Wrong client id, or the app is not multitenant (step 1.2). |
| `AADSTS50020` / `AADSTS50194` | The app is single-tenant. Make it multitenant. |

## Known gaps, untested live

- Whether Graph accepts `uniqueBody` in a list request. If it refuses (400), the request is retried without it.
- Whether a reply sent with `replyAll` and a plain-text body still gets Outlook's quoted copy of the thread appended.
- Replies go to everyone on the thread (reply all), not just the sender.
- Threads are read from all folders, so Deleted Items or Junk copies can show up in a conversation.
- Each poll makes one request per conversation, 3 at a time. That is heavy with a large inbox.

---
name: auth-deploy-check
description: Use after a change to sign-in or authorization reaches production (auth views and controllers, User, UserAuth, the :browser or :api pipeline, OAuth/MCP, endpoint or cookie configuration, Resend or a provider's sign-in), together with the general deploy check.
---

# Auth deploy check

CI does not prove that sign-in works in production. The tests run no
JavaScript and no websocket, send emails through a test adapter and sign in
through fake providers. Run this check after the general deploy check whenever a
deployed change touches `lib/firmowid_web/auth/`, `lib/firmowid/core/user.ex`,
`user_auth.ex`, the `:browser` or `:api` pipeline in the router, OAuth/MCP,
or the configuration of the endpoint, cookies, Resend or a
provider (Google, Facebook, Microsoft, Apple).

## Check it yourself

Use the sandbox browser with a clean profile, and open
`https://firmowid.pl/?internal=1` first.

- `/zaloguj`: the LiveView connects (the `/live` websocket answers 101, the
  console shows no errors), and clicking "Zaloguj się e-mailem" shows the email
  field with focus. Do not send a code.
- `/zaloguj-haslem` and `/zaloguj` answer 200. The `_firmowid_key` cookie has
  `Secure; HttpOnly; SameSite=Lax` and no `Domain` attribute.
- The Google link on `/zaloguj` redirects to Google with
  `redirect_uri=https://firmowid.pl:443/auth/user/google/callback` (do not sign
  in). Google shows no `redirect_uri_mismatch` error.
- Facebook, Microsoft and Apple show a button only when their credentials are set.
  Each one shown leads to the provider with
  `redirect_uri=https://firmowid.pl:443/auth/user/<provider>/callback`, and the
  provider shows no error about the address.
- Sentry 30 minutes after the deploy: no `InvalidCSRFTokenError`, no `Assent`
  errors, no Resend delivery errors and no new errors from `FirmowidWeb.Auth`
  modules.

## Ask the user

What needs a real account goes to the user in the report's "Od ciebie" section:

1. Sign-in with a code: the code arrives within a minute, the link in the email
   leads to `https://firmowid.pl` and fills in the code, "Wyślij nowy kod"
   works.
2. Sign-in with a real account of each provider shown. Facebook asks for a code from
   the email the first time, and not the second. Apple returns with a posted form,
   which only a real sign-in proves.
3. The `remember_me` cookie after sign-in:
   `Max-Age=2592000; Secure; HttpOnly; SameSite=Lax`.
4. A browser signed in before the deploy is still signed in; after closing and
   reopening the browser the app opens without the sign-in page; signing out
   ends on `/zaloguj`.
5. An MCP client (for example ChatGPT) connects all the way.

# Vivah Khata — शादी का हर हिसाब, एक जगह

The Hindi wedding ledger opens after sign-in. The Android app wraps the same interface and uses Android's file picker, export, print and foreground notification services.

Enable Supabase email/password authentication and disable email confirmation for this password-only deployment. Users register with their name, password and either a mobile number or an email address. The mobile number is normalized and mapped to a reserved internal sign-in identifier. No SMS or email verification is sent. An existing email account retains its existing credentials and backup. Each account has separate local storage, and Supabase row-level policies restrict cloud backups to their owner.

## Feature review

| Area | Review |
| --- | --- |
| Images and navigation | The original contains a ledger logo and SVG interface icons embedded in the HTML. It has no external photo files. The six views are Home, Borrowing, Expenses, Loans, Repayments and Records. |
| Home and budget | Shows wedding spending, budget usage, private borrowing, repayments and vendor balances. Bank EMI entries are excluded from private-loan totals. |
| Borrowing | Preserves lender details, optional monthly interest, lender statements, reminders and principal or interest repayments. Interest uses the original simple monthly convention with a 30-day proration for partial months. Month anniversaries are clamped to the last valid calendar day. |
| Expenses | Supports predefined and custom categories, paid amounts and vendor advances. Payments above a vendor's remaining balance are rejected. |
| Bank loans | Records installments, advances the payment calendar and shows installment status. Month-end dates retain the original due-day anchor. Use the bank statement for exact principal and interest allocation. |
| Records | Preserves local search, CSV export, JSON backup and restore, printing, and explicit data deletion. |
| Cloud | An authenticated user's private snapshot can be saved to Supabase or restored from a second device. Save and restore are explicit actions. |
| Notifications | Android and browser notifications depend on user permission and an open app or page. |

## Supabase and Vercel

1. Apply `supabase/migrations/202611260001_diary_backups.sql` to the project's database. Create the intended diary user with email/password in Supabase Auth.
2. Set `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` in Vercel and in the GitHub repository Actions variables. Use the key beginning with `sb_publishable_`.
3. Deploy the repository on Vercel. The included configuration generates the client config and publishes `web/`.
4. In the hosted diary, open Records and sign in to Cloud Backup. Save on one device, then test restoring on a second device. Save a JSON backup from the original HTML and restore it into the new app to move existing records.

## Android

GitHub Actions builds a debug APK under the artifact name `shaadi-diary-android`. For a local build, install JDK 17, Android SDK 35, and Gradle 8.11.1. From the repository root, run `node scripts/configure-cloud.cjs` and then `gradle -p android :app:assembleDebug`. The APK is written to `android/app/build/outputs/apk/debug/app-debug.apk`. The app supports Android 11 and newer.

# New order notifications (WhatsApp + Email + Admin Dashboard)

The project now includes three notification paths:

1. **Admin Dashboard:** live `orders` INSERT subscription with an in-page alert. The admin can also enable browser notifications from the Orders page.
2. **Email:** Supabase Database Webhook calls the `order-notifications` Edge Function, which sends an email through Resend.
3. **WhatsApp:** the same Edge Function sends an approved WhatsApp Cloud API template message to your notification phone.

## 1. Apply the database migration

Run `supabase/migrations/20261220150000_order_notifications.sql` in the Supabase SQL Editor (or deploy migrations with the Supabase CLI). This enables realtime events for the `orders` table.

## 2. Deploy the Edge Function

From the project folder, run:

```bash
supabase functions deploy order-notifications --no-verify-jwt
```

The webhook is protected by a separate random secret header. Do not put any of these secrets in the frontend `.env` file.

## 3. Add Edge Function secrets

In Supabase Dashboard → Edge Functions → Secrets, add:

- `ORDER_WEBHOOK_SECRET`: generate a long random secret (at least 32 random characters).
- `ORDER_NOTIFICATION_EMAIL_TO`: the email address where you want new-order alerts.
- `ORDER_NOTIFICATION_EMAIL_FROM`: a sender address on a domain verified in Resend, e.g. `KASSAN Orders <orders@yourdomain.com>`.
- `RESEND_API_KEY`: your Resend API key.
- `ORDER_NOTIFICATION_WHATSAPP_TO`: your personal/admin WhatsApp number with country code, digits only, e.g. `9198XXXXXXXX`. This is the destination for alerts; it is separate from the public store WhatsApp number.
- `WHATSAPP_ACCESS_TOKEN`: a Meta WhatsApp Cloud API access token.
- `WHATSAPP_PHONE_NUMBER_ID`: the sender phone-number ID from the Meta WhatsApp app.
- `WHATSAPP_ORDER_TEMPLATE_NAME`: approved WhatsApp template name; defaults to `new_order_alert`.
- `WHATSAPP_ORDER_TEMPLATE_LANGUAGE`: template language code; defaults to `en`.

### WhatsApp template required

Create and get approval for a WhatsApp message template named `new_order_alert` (or set the secret to your approved template name). Its BODY must contain exactly three text placeholders, in this order:

`New KASSAN order {{1}}. Customer: {{2}}. Total: {{3}}.`

WhatsApp requires approved templates for business-initiated messages outside the customer-service window. The template must be approved in Meta before notifications can be delivered.

### Email sender required

Verify your sending domain in Resend and use an address from that verified domain for `ORDER_NOTIFICATION_EMAIL_FROM`.

## 4. Create the Supabase Database Webhook

In Supabase Dashboard → Database → Webhooks, create an HTTP webhook with:

- Name: `notify-new-orders`
- Table: `public.orders`
- Event: `INSERT` only
- Method: `POST`
- URL: `https://YOUR_PROJECT_REF.supabase.co/functions/v1/order-notifications`
- Headers:
  - `Content-Type: application/json`
  - `x-order-webhook-secret: THE_SAME_VALUE_AS_ORDER_WEBHOOK_SECRET`

Keep the webhook secret private. The database webhook should send the standard Supabase payload with `type`, `table`, and `record`.

## 5. Test it

Place a small test order. Confirm that:

- the order appears in Admin → Orders without refreshing;
- an in-page alert appears (enable browser alerts once if desired);
- the configured email arrives;
- the WhatsApp template arrives.

Check Supabase Edge Function logs if either external notification fails. The Admin Dashboard live alert does not depend on Resend or Meta credentials.

## Important

The ZIP contains the integration code, but external email/WhatsApp delivery is not active until you configure the provider accounts, secrets, migration, Edge Function deployment, and Database Webhook above. Never expose the Supabase service-role key or provider tokens in `VITE_` frontend environment variables.

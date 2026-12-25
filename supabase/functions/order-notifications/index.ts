import { createClient } from 'npm:@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-order-webhook-secret',
};

const escapeHtml = (value: unknown) => {
  const replacements: Record<string, string> = {
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
  };
  return String(value ?? '').replace(/[&<>"']/g, (char) => replacements[char] ?? char);
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return new Response('Method not allowed', { status: 405, headers: corsHeaders });

  const expectedSecret = Deno.env.get('ORDER_WEBHOOK_SECRET');
  if (!expectedSecret || req.headers.get('x-order-webhook-secret') !== expectedSecret) {
    return new Response('Unauthorized', { status: 401, headers: corsHeaders });
  }

  try {
    const event = await req.json();
    if (event?.type !== 'INSERT' || event?.table !== 'orders' || !event?.record?.id) {
      return Response.json({ ok: true, skipped: true }, { headers: corsHeaders });
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    if (!supabaseUrl || !serviceRoleKey) throw new Error('Supabase server credentials are not configured.');

    const admin = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });
    const [{ data: order, error: orderError }, { data: items, error: itemsError }] = await Promise.all([
      admin.from('orders').select('*').eq('id', event.record.id).single(),
      admin.from('order_items').select('product_name, variant_label, quantity, line_total').eq('order_id', event.record.id),
    ]);
    if (orderError || !order) throw orderError ?? new Error('Order was not found.');
    if (itemsError) throw itemsError;

    const emailTo = Deno.env.get('ORDER_NOTIFICATION_EMAIL_TO');
    const resendKey = Deno.env.get('RESEND_API_KEY');
    const emailFrom = Deno.env.get('ORDER_NOTIFICATION_EMAIL_FROM');
    const whatsappTo = Deno.env.get('ORDER_NOTIFICATION_WHATSAPP_TO');
    const whatsappToken = Deno.env.get('WHATSAPP_ACCESS_TOKEN');
    const whatsappPhoneNumberId = Deno.env.get('WHATSAPP_PHONE_NUMBER_ID');
    const templateName = Deno.env.get('WHATSAPP_ORDER_TEMPLATE_NAME') ?? 'new_order_alert';
    const templateLanguage = Deno.env.get('WHATSAPP_ORDER_TEMPLATE_LANGUAGE') ?? 'en';

    const itemLines = (items ?? []).map((item) =>
      `${item.product_name} (${item.variant_label}) × ${item.quantity} — ₹${Number(item.line_total).toLocaleString('en-IN')}`,
    );
    const total = `₹${Number(order.total).toLocaleString('en-IN')}`;
    const results: Record<string, string> = {};

    if (emailTo && resendKey && emailFrom) {
      const html = `
        <h2>New KASSAN DRY FRUIT order</h2>
        <p><strong>Order:</strong> ${escapeHtml(order.order_number)}</p>
        <p><strong>Customer:</strong> ${escapeHtml(order.full_name)}</p>
        <p><strong>Phone:</strong> ${escapeHtml(order.phone)}</p>
        <p><strong>Email:</strong> ${escapeHtml(order.email)}</p>
        <p><strong>Address:</strong> ${escapeHtml([order.line1, order.line2, order.city, order.state, order.pincode].filter(Boolean).join(', '))}</p>
        <p><strong>Payment:</strong> ${escapeHtml(order.payment_method)} (${escapeHtml(order.payment_status)})</p>
        <h3>Items</h3><ul>${itemLines.map((line) => `<li>${escapeHtml(line)}</li>`).join('')}</ul>
        <p><strong>Total: ${escapeHtml(total)}</strong></p>
      `;
      const response = await fetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: { Authorization: `Bearer ${resendKey}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ from: emailFrom, to: [emailTo], subject: `New order ${order.order_number} — KASSAN`, html }),
      });
      results.email = response.ok ? 'sent' : `failed (${response.status})`;
      if (!response.ok) console.error('Resend error:', await response.text());
    } else {
      results.email = 'not configured';
    }

    if (whatsappTo && whatsappToken && whatsappPhoneNumberId) {
      const response = await fetch(`https://graph.facebook.com/v21.0/${whatsappPhoneNumberId}/messages`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${whatsappToken}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          messaging_product: 'whatsapp',
          to: whatsappTo.replace(/\D/g, ''),
          type: 'template',
          template: {
            name: templateName,
            language: { code: templateLanguage },
            components: [{
              type: 'body',
              parameters: [
                { type: 'text', text: String(order.order_number) },
                { type: 'text', text: String(order.full_name) },
                { type: 'text', text: total },
              ],
            }],
          },
        }),
      });
      results.whatsapp = response.ok ? 'sent' : `failed (${response.status})`;
      if (!response.ok) console.error('WhatsApp Cloud API error:', await response.text());
    } else {
      results.whatsapp = 'not configured';
    }

    return Response.json({ ok: true, notifications: results }, { headers: corsHeaders });
  } catch (error) {
    console.error('Order notification error:', error);
    return Response.json({ error: error instanceof Error ? error.message : 'Notification failed.' }, { status: 500, headers: corsHeaders });
  }
});

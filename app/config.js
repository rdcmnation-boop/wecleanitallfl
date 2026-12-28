// We Clean It All — app settings.
// Leave SUPABASE_URL empty to run in DEMO mode (everything saved only in this browser).
// To go live: paste your Supabase Project URL and "anon public" key (Supabase → Project Settings → API).
// The anon key is designed to be public; the database's Row Level Security protects the data.
window.WCIA_CONFIG = {
  SUPABASE_URL: "https://fqajygzjteauxornipva.supabase.co",
  SUPABASE_ANON_KEY: "sb_publishable_29CglvTchKfNHjhNnQCkdA_MorPe_51",
  // Let people book without an account (anonymous guest). Demo mode always allows it.
  // ON by owner decision. Still to do: apply marketplace/supabase/guest_booking.sql (bot limits) and turn on
  // "Allow anonymous sign-ins" + the Phone provider in Supabase Auth. Without them the flow falls back safely.
  GUEST_BOOKING: true,
  // How guests prove they are a person: "email" (free, works now: a code to their email) or "phone"
  // (code by WhatsApp, then SMS; needs the Phone provider with Twilio in Supabase Auth).
  GUEST_VERIFY: "email",
  // Google Maps key (Maps Embed API, enabled in a Google Cloud project with billing). Empty = no map, directions button only.
  GOOGLE_MAPS_KEY: "",
  // Brain assistants (customer, cleaner, owner). Keep false until the 'brain' function is deployed in Supabase
  // and ANTHROPIC_API_KEY is set. Demo mode always shows them.
  BRAIN_ON: true,
  // Fair price for cleaners (Miami market, Nov 2026: visits average about $158-$278).
  // Standard cleaning per hour, heavier work (deep, move, post-construction, windows, carpet) per hour,
  // and the smallest job (covers travel and supplies). Clients can add more, never less.
  SUGGESTED_HOURLY: 45,
  DEEP_HOURLY: 55,
  MIN_JOB: 120,
  // Owner contact shown to customers and cleaners.
  CHAT_URL: "https://charoncita-panel.onrender.com/c/c4aa9fca-0ba0-4010-a9a0-b8a8e1e3e6de", // business chat (Charoncita), opens in its own tab
  BUSINESS_PHONE: "9543209303",
  // Public half of the key that signs phone alerts (made at launch). Empty = the phone alert button is hidden.
  VAPID_PUBLIC: "",
  BUSINESS_EMAIL: "wecleanitallfl@gmail.com",
  APP_URL: "https://www.wecleanitallfl.com/"
};

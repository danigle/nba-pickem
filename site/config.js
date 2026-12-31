// Supabase → Project Settings → API Keys. Use the publishable key
// (sb_publishable_...) or the legacy anon key. Both are safe to publish.
// NEVER put the secret / service_role key here.
window.PICKEM_CONFIG = {
  supabaseUrl: "https://sfcqadtdfgxtmwkdomeb.supabase.co",
  supabaseAnonKey: "sb_publishable_EMTLNQBvB3cqvWCVC70_7w_LFJe5_CJ",
  // Shown wherever people may need help: forgotten passwords, deleting an account.
  contactEmail: "nba-pickem@dackie.com",
  // Cloudflare Turnstile's site key (public; the secret key goes in Supabase).
  // Empty = no bot check. Needed before sign-up opens to people without an invite.
  turnstileSiteKey: "",
  // true = "Create an account" only shows on invite links. The rule itself is
  // check_sign_up() in the database, switched on in Supabase; change both together.
  inviteOnly: true,
};

// Survey settings. This file is public: only put the Supabase *publishable*
// (anon) key here, never the secret / service_role key.
//
// Leave supabaseUrl empty to run in demo mode (nothing is saved).
window.SURVEY_CONFIG = {
  supabaseUrl: "https://hmnfwsbjddicawostvyk.supabase.co",          // e.g. "https://abcdefghijkl.supabase.co"
  supabaseKey: "sb_publishable_ze_rrnby-Zm7FzbzVwgwBg_6-r9XFiJ",          // Project Settings -> API Keys -> publishable (or legacy anon) key
  followUp: true,           // ask the yes/no follow-up after each pair
  contactEmail: "ella.gallagher26@imperial.ac.uk"  // shown on the consent page; replace before launch
};

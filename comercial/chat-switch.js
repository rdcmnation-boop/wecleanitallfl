// Shows the "Chat with us" links only while the owner's chat switch is on. If the switch can't be read, they stay hidden.
(function () {
  "use strict";
  var c = window.WCIA_CONFIG || {};
  if (!c.SUPABASE_URL || !c.CHAT_URL) return;
  function check() {
    if (document.hidden) return;
    fetch(c.SUPABASE_URL + "/rest/v1/rpc/chat_info", { method: "POST", headers: { apikey: c.SUPABASE_ANON_KEY, "Content-Type": "application/json" }, body: "{}" })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (d) { if (d) document.querySelectorAll("[data-chat]").forEach(function (e) { e.hidden = d.on !== true; }); })
      .catch(function () {});
  }
  check();
  setInterval(check, 60000);
  document.addEventListener("visibilitychange", check);
  window.addEventListener("pageshow", function (e) { if (e.persisted) check(); });
})();

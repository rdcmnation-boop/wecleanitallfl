// Sarahlinda: website assistant for WE CLEAN IT ALL. Always English. Rule-based: no AI service, no outside company, no cost.
// She never gives a price and never confirms a booking. She stays hidden until the owner turns her on.
(function () {
  "use strict";
  var C = window.WCIA_CONFIG || {}, T = window.SARAH_TEST || null, PHONE = "954-320-9303", EMAIL = "wecleanitallfl@gmail.com";
  // In the app (data-embed) there is no floating button: the app shows its own and calls SARAH.open().
  var EMBED = !!(document.currentScript && document.currentScript.dataset.embed);
  function rpc(fn, body) {
    if (T) return T(fn, body);
    return fetch(C.SUPABASE_URL + "/rest/v1/rpc/" + fn, { method: "POST", headers: { apikey: C.SUPABASE_ANON_KEY, "Content-Type": "application/json" }, body: JSON.stringify(body || {}) })
      .then(function (r) { return r.json().catch(function () { return null; }).then(function (d) { if (!r.ok) throw new Error((d && d.message) || "error"); return d; }); });
  }
  var START = ["Get a quote", "Services", "Areas", "Talk to a person"];
  var Q = [
    { k: "type", l: "Business type", q: "What type of place do you need cleaned?", c: ["Office", "Warehouse", "School", "Airport facility", "Government building", "Other business"] },
    { k: "city", l: "City", q: "What city is it in?", c: ["Sunrise", "Plantation", "Fort Lauderdale", "Miami"] },
    { k: "size", l: "Size", q: "About how big is the space, in square feet?", c: ["Under 5,000", "5,000 to 20,000", "20,000 to 50,000", "Over 50,000", "Not sure"] },
    { k: "often", l: "How often", q: "How often do you need cleaning?", c: ["Daily", "Weekly", "Monthly", "One time", "Not sure"] },
    { k: "when", l: "Best time", q: "When could we clean?", c: ["Evenings or nights", "Daytime", "Weekends", "Flexible"] },
    { k: "name", l: "Name", q: "Thank you. What is your name?", c: [] },
    { k: "phone", l: "Phone", q: "What phone number should our team call?", c: [] },
    { k: "notes", l: "Notes", q: "Anything else we should know? Please don't send passwords or access codes.", c: ["No, that's all"] }
  ];
  var OFFER = "\n\nWould you like me to take the details?";
  var A = {
    urgent: "If anyone is in danger, call 911 now. For an urgent cleaning need, call " + PHONE + ".",
    who: "I'm Sarahlinda, a virtual assistant for WE CLEAN IT ALL. I'm not a person, but our team reads every request.",
    problem: "I'm sorry about that. Please call or text " + PHONE + " so a person can help you.",
    person: "Of course. Call or text " + PHONE + ", or email " + EMAIL + ".",
    job: "Thank you for your interest. Cleaners and cleaning companies can sign up at www.wecleanitallfl.com. Choose Cleaner to start.",
    home: "We clean businesses only, not homes. If you have a commercial space, I'm glad to help.",
    trust: "That is a question for our team, so you get the right answer. Call or text " + PHONE + ", or leave your details and we will contact you.",
    price: "Every space is different, so I can't give a price here. Our team looks at the size, the schedule and the work, then sends you a quote." + OFFER,
    book: "I can't confirm a date myself. I can take your details, and our team will contact you to agree on a time.",
    areas: "We serve businesses across Broward and Miami-Dade.",
    hours: "We offer flexible scheduling, including evenings, so cleaning doesn't get in the way of your business.",
    services: "We clean commercial spaces:\n• Offices and workspaces\n• Commercial buildings\n• Restaurants, banks and small hotels\n• Deep cleaning\n• Daily, weekly or monthly cleaning\n\nWe can work in the evening, after you close.",
    thanks: "You're welcome!", hi: "Hello! How can I help you today?",
    spanish: "I can help you in English. To speak with a person, call or text " + PHONE + ".",
    unknown: "I'm not sure about that one. I can take your details for a quote, or you can talk to a person."
  };
  // First match wins: safety and people come before sales.
  var R = [
    ["urgent", /\b(emergency|911|fire|flood|gas leak|chemical spill|biohazard)\b/], ["who", /\bare you (a |an )?(real |actual )?(person|human|robot|bot|ai|machine)\b|\bwho are you\b/],
    ["problem", /\b(complain|problem|damage|broke my|stole|refund|unhappy|cancel|reschedule)/], ["person", /\b(person|human|someone|agent|call me|talk|speak|phone number|contact)\b/],
    ["job", /\b(jobs?|hiring|work for you|apply|employment|subcontract\w*)\b/], ["home", /\b(houses?|homes?|apartments?|condos?|residential|airbnb)\b/],
    ["trust", /\b(insur|licens|bonded|background check|certificate|contract|w-?9)/], ["price", /\b(price|prices|pricing|cost|how much|rates?|charge|estimate|discount|cheap)|\$/],
    ["quote", /\b(quote|proposal|need|want|looking for)\b/], ["book", /\b(book|booking|schedule|appointment|available|tomorrow|today|tonight)\b/],
    ["areas", /\b(areas?|where|city|cities|location|miami|broward|sunrise|plantation|weston|davie|tamarac|doral|brickell|lauderdale)\b/], ["hours", /\b(hours?|open|close|night|evenings?|weekends?)\b/],
    ["services", /\b(services?|clean|cleaning|floors?|carpets?|windows?|restrooms?|offices?|warehouses?|schools?|offer)\b/],
    ["thanks", /\b(thanks|thank you|bye)\b/], ["hi", /^(hi|hello|hey|good (morning|afternoon|evening))\b/]
  ];
  var ES = /[¿¡ñ]|\b(hola|limpieza|cuanto|cuánto|precio|necesito|quiero|gracias|buenos|buenas|oficina|servicio|donde|dónde|ayuda)\b/i;
  var CARD = /\b(?:\d[ -]?){13,16}\b/;
  var log = [], chips = START, step = -1, d = {}, edit = false, sending = false, box, L, K, I;
  function el(t, c, x) { var e = document.createElement(t); if (c) e.className = c; if (x != null) e.textContent = x; return e; }
  function draw() {
    L.replaceChildren.apply(L, log.map(function (m) { return el("div", "m " + m[0], m[1]); }));
    K.replaceChildren.apply(K, chips.map(function (c) { var b = el("button", c === "Send request" ? "go" : "", c); b.type = "button"; b.addEventListener("click", function () { hear(c); }); return b; }));
    if (chips.indexOf("Send request") >= 0) { var p = el("p", "", "By sending, you agree that WE CLEAN IT ALL may call or text you about this request. "), a = el("a", "", "Privacy"); a.href = "/privacy/"; p.append(a); K.append(p); }
    L.scrollTop = L.scrollHeight;
  }
  function say(x, c) { log.push(["s", x]); if (c) chips = c; draw(); }
  function ask(i, pre) { step = i; say((pre ? pre + "\n\n" : "") + Q[i].q, Q[i].c.concat("Stop")); }
  function review() { step = -1; edit = false; say("Please check your request:\n\n" + Q.map(function (q) { return q.l + ": " + (d[q.k] || "-"); }).join("\n") + "\n\nNothing is booked yet. A person will contact you with a quote.", ["Send request", "Change something"]); }
  function answer(x) {
    var q = Q[step];
    if (CARD.test(x)) { log[log.length - 1][1] = "(card number removed)"; return say("Please don't send card numbers here. Can you answer without it?"); }
    if (q.k === "phone") { var n = x.replace(/\D/g, ""); if (n.length === 11 && n[0] === "1") n = n.slice(1); if (n.length !== 10) return say("That number doesn't look complete. Please type 10 digits, like 954-555-0123."); x = n.replace(/(...)(...)(....)/, "$1-$2-$3"); }
    if (q.k !== "notes" && x.length < 2) return say("Please type a little more.");
    if (q.k !== "notes" && x.length > 120) return say("Please use a shorter answer.");
    d[q.k] = x === "No, that's all" ? "None" : x;
    if (edit || step === Q.length - 1) return review();
    ask(step + 1);
  }
  function send() {
    if (sending) return; sending = true; chips = []; say("Sending...");
    var p = { consent: true, website: "" }; Q.forEach(function (q) { p[q.k] = d[q.k]; }); if (p.notes === "None") p.notes = "";
    rpc("sarah_submit", { p: p }).then(function () { d = {}; log.pop(); say("Thank you! Our team has your request and will contact you.\n\nNothing is booked until a person confirms it with you.", START); })
      .catch(function (e) { log.pop(); var m = String(e && e.message);
        if (m.indexOf("too_many") >= 0) return say("We've received a lot of requests. Please call or text " + PHONE + " and a person will help you.", ["Send request", "Change something"]);
        say("Your request was not sent. Please try again, or call or text " + PHONE + ".", ["Send request", "Change something"]); })
      .then(function () { sending = false; });
  }
  function hear(x) {
    x = String(x).trim().slice(0, 300); if (!x || sending) return;
    log.push(["u", x]); var l = x.toLowerCase(), hit = null, i;
    for (i = 0; i < R.length; i++) if (R[i][1].test(l)) { hit = R[i][0]; break; }
    if (l === "stop" && step >= 0) { step = -1; edit = false; return say("No problem. How else can I help?", START); }
    if (step >= 0) {
      if (hit && hit !== "quote" && Q[step].c.indexOf(x) < 0 && (/\?$/.test(l) || hit === "urgent" || /^(how much|talk to|speak)/.test(l))) return ask(step, A[hit].replace(OFFER, ""));
      return answer(x);
    }
    if (d.phone) {
      if (x === "Send request") return send();
      if (x === "Change something") return say("What would you like to change?", Q.map(function (q) { return q.l; }));
      for (i = 0; i < Q.length; i++) if (Q[i].l === x) { edit = true; return ask(i); }
    }
    if (CARD.test(x)) { log[log.length - 1][1] = "(card number removed)"; return say("Please don't send card numbers here.", START); }
    if (ES.test(x)) return say(A.spanish, START);
    if (x === "Get a quote" || hit === "quote") return ask(0, "I'll ask a few short questions.");
    say(A[{ Services: "services", Areas: "areas", "Talk to a person": "person" }[x] || hit || "unknown"], START);
  }
  var CSS = "#sarah-btn{position:fixed;right:16px;bottom:calc(90px + env(safe-area-inset-bottom,0px));z-index:46;min-height:50px;padding:0 20px;border:0;border-radius:25px;background:#a2ea4f;color:#0a1405;font:700 15px Montserrat,sans-serif;cursor:pointer}" +
    "#sarah{margin:0;padding:0;position:fixed;right:16px;bottom:calc(16px + env(safe-area-inset-bottom,0px));z-index:90;width:min(390px,calc(100vw - 32px));height:min(640px,calc(100dvh - 90px));display:flex;flex-direction:column;background:#08110b;color:#f2f3f1;border:1px solid #a2ea4f;border-radius:18px;overflow:hidden;font:16px/1.5 'Source Sans 3',system-ui,sans-serif}" +
    "#sarah[hidden],#sarah-btn[hidden]{display:none}#sarah .h{display:flex;align-items:center;gap:10px;padding:12px 14px;border-bottom:1px solid rgba(162,234,79,.26)}#sarah .h div{flex:1}#sarah h2{margin:0;font:700 18px/1.2 Montserrat,sans-serif}#sarah .h p{margin:2px 0 0;color:#a6b5aa;font-size:14px}" +
    "#sarah button{min-height:44px;padding:0 15px;border:1px solid #a2ea4f;border-radius:22px;background:none;color:#f2f3f1;font:600 15px 'Source Sans 3',system-ui,sans-serif;cursor:pointer}#sarah button.go{background:#a2ea4f;color:#0a1405}" +
    "#sarah .l{flex:1;overflow-y:auto;padding:14px;display:flex;flex-direction:column;gap:9px;background:#030605}#sarah .m{max-width:86%;padding:10px 14px;border-radius:16px;white-space:pre-line;overflow-wrap:anywhere}#sarah .s{align-self:flex-start;background:#122017}#sarah .u{align-self:flex-end;background:#a2ea4f;color:#0a1405}" +
    "#sarah .k{display:flex;flex-wrap:wrap;gap:8px;padding:10px 14px;max-height:200px;overflow-y:auto}#sarah .k p{margin:0;font-size:14px;color:#a6b5aa}#sarah a{color:#a2ea4f}#sarah form{display:flex;gap:8px;padding:10px 14px;border-top:1px solid rgba(162,234,79,.26)}#sarah input{flex:1;min-width:0;min-height:46px;padding:0 14px;border:1px solid rgba(162,234,79,.4);border-radius:23px;background:#030605;color:#f2f3f1;font-size:16px}#sarah :focus-visible,#sarah-btn:focus-visible{outline:2px solid #dcffad;outline-offset:2px}";
  function build() {
    var st = el("style", "", CSS), b = el("button", "", "Ask Sarahlinda"), h = el("div", "h"), n = el("div"), x = el("button", "", "Close"), f = el("form"), g = el("button", "go", "Send");
    b.id = "sarah-btn"; b.type = x.type = "button"; box = el("section"); box.id = "sarah"; box.hidden = true; box.setAttribute("aria-label", "Chat with Sarahlinda");
    n.append(el("h2", "", "Sarahlinda"), el("p", "", "Virtual assistant")); h.append(n, x); L = el("div", "l"); L.setAttribute("role", "log"); L.setAttribute("aria-live", "polite"); K = el("div", "k");
    I = el("input"); I.maxLength = 300; I.placeholder = "Type your message"; I.setAttribute("aria-label", "Your message"); I.autocomplete = "off"; f.append(I, g); box.append(h, L, K, f); document.body.append(st, b, box);
    function open(o) { box.hidden = !o; b.hidden = o || EMBED; if (o && !log.length) say("Hello! I'm Sarahlinda, the virtual assistant for WE CLEAN IT ALL. We clean businesses in Broward and Miami-Dade.\n\nHow can I help you?", START); if (o || !EMBED) (o ? I : b).focus({ preventScroll: true }); }
    if (EMBED) b.hidden = true;
    window.SARAH = { on: true, open: function () { open(true); } };
    b.addEventListener("click", function () { open(true); }); x.addEventListener("click", function () { open(false); });
    box.addEventListener("keydown", function (e) { if (e.key === "Escape") open(false); });
    f.addEventListener("submit", function (e) { e.preventDefault(); var v = I.value; I.value = ""; hear(v); });
    return b;
  }
  var btn = null;
  function check() {
    if (document.hidden || (!T && !C.SUPABASE_URL)) return;
    rpc("sarah_info").then(function (r) { var on = !!(r && r.on === true); var was = !!(window.SARAH && window.SARAH.on);
      if (on && !btn) btn = build(); else if (btn) { window.SARAH.on = on; if (!on) { btn.hidden = true; box.hidden = true; } else if (box.hidden) btn.hidden = EMBED; }
      if (on !== was) window.dispatchEvent(new Event("sarah")); }).catch(function () {});
  }
  check(); setInterval(check, 60000); document.addEventListener("visibilitychange", check);
})();

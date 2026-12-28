// Sarahlinda pilot: cleaning companies only. Rule-based, English, no server.
// The customer sends the finished request from their own text or email app. No request is stored anywhere.
{
  const $ = (id) => document.getElementById(id);
  const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
  const btn = (text, fn, cls) => { const b = el("button", cls, text); b.type = "button"; b.addEventListener("click", fn); return b; };
  const phone = (x) => { let n = x.replace(/\D/g, ""); if (n.length === 11 && n[0] === "1") n = n.slice(1); return n.length === 10 ? n.replace(/(...)(...)(....)/, "$1-$2-$3") : null; };
  let biz = { name: "Sample Cleaning Co.", phone: "555-010-0100", email: "owner@example.com", areas: "Broward and Miami-Dade", hours: "Monday to Friday, 08:00 to 18:00, and evenings by request", services: ["Office cleaning", "Building cleaning", "Floor cleaning", "Deep cleaning"], note: "We clean businesses only, not homes." };
  let view = "chat", talk = [], chips = [], step = -1, d = {}, edit = false, ready = false, last = null;
  const START = ["Get a quote", "Services", "Areas", "Hours", "Talk to a person"];
  const Q = () => [
    { k: "service", l: "Service", q: "What do you need?", c: biz.services },
    { k: "type", l: "Place", q: "What type of place is it?", c: ["Office", "Warehouse", "School", "Store or restaurant", "Other business"] },
    { k: "city", l: "City", q: "What city is it in?", c: [] },
    { k: "size", l: "Size", q: "About how big is the space, in square feet?", c: ["Under 5,000", "5,000 to 20,000", "Over 20,000", "Not sure"] },
    { k: "often", l: "How often", q: "How often do you need cleaning?", c: ["Daily", "Weekly", "Monthly", "One time", "Not sure"] },
    { k: "name", l: "Name", q: "What is your name?", c: [] },
    { k: "phone", l: "Phone", q: "What phone number should they call?", c: [] },
    { k: "notes", l: "Notes", q: "Anything else they should know? Please don't send passwords or access codes.", c: ["No, that's all"] }
  ];
  const line = (x) => Q().map((q) => q.l + ": " + (x[q.k] || "-")).join("\n");
  const message = (x) => "New request for " + biz.name + "\n\n" + line(x) + "\n\nYou may call or text me about this request.\nWritten with Sarahlinda, virtual assistant.";
  const OFFER = "\n\nWould you like to leave a request?";
  const A = (k) => ({
    urgent: "If anyone is in danger, call 911 now. For an urgent cleaning need, call " + biz.phone + ".",
    who: "I'm Sarahlinda, a virtual assistant for " + biz.name + ". I'm not a person. I help you write a request that you send to the team.",
    problem: "I'm sorry about that. Please call " + biz.phone + " so a person can help you.",
    person: "Of course. Call or text " + biz.phone + (biz.email ? ", or email " + biz.email : "") + ".",
    trust: "That is a question for the team. Please call " + biz.phone + ".",
    price: "Every space is different, so I can't give a price here. The team will give you a quote." + OFFER,
    book: "I can't confirm a date. The team will agree on a time with you." + OFFER,
    areas: "We serve: " + (biz.areas || "please call " + biz.phone) + ".", hours: "Our hours: " + (biz.hours || "please call " + biz.phone) + ".",
    services: "We offer:\n" + biz.services.map((s) => "• " + s).join("\n") + (biz.note ? "\n\n" + biz.note : ""),
    thanks: "You're welcome!", hi: "Hello! How can I help you today?",
    spanish: "I can help you in English. To speak with a person, call " + biz.phone + ".",
    unknown: "I'm not sure about that one. You can leave a request, or call " + biz.phone + "."
  })[k];
  // First match wins: safety and people come before sales.
  const R = [
    ["urgent", /\b(emergency|911|fire|flood|gas leak|chemical spill|biohazard)\b/], ["who", /\bare you (a |an )?(real |actual )?(person|human|robot|bot|ai|machine)\b|\bwho are you\b/],
    ["problem", /\b(complain|problem|damage|broke my|stole|refund|unhappy|cancel|reschedule)/], ["person", /\b(person|human|someone|agent|call me|talk|speak|phone number|contact)\b/],
    ["trust", /\b(insur|licens|bonded|background check|certificate|contract|w-?9|jobs?\b|hiring)/], ["price", /\b(price|prices|pricing|cost|how much|rates?|charge|estimate|discount|cheap)|\$/],
    ["quote", /\b(quote|proposal|need|want|looking for)\b/], ["book", /\b(book|booking|schedule|appointment|available|tomorrow|today|tonight)\b/],
    ["areas", /\b(areas?|where|city|cities|location)\b/], ["hours", /\b(hours?|open|close|night|evenings?|weekends?)\b/],
    ["services", /\b(services?|clean|cleaning|floors?|carpets?|windows?|offices?|warehouses?|schools?|houses?|homes?|apartments?|offer)\b/],
    ["thanks", /\b(thanks|thank you|bye)\b/], ["hi", /^(hi|hello|hey|good (morning|afternoon|evening))\b/]
  ];
  const ES = /[¿¡ñ]|\b(hola|limpieza|cuanto|cuánto|precio|necesito|quiero|gracias|buenos|buenas|oficina|servicio|donde|dónde|ayuda)\b/i;
  const CARD = /\b(?:\d[ -]?){13,16}\b/;
  const say = (x, c) => { talk.push(["s", x]); if (c) chips = c; draw(); };
  const ask = (i, pre) => { step = i; say((pre ? pre + "\n\n" : "") + Q()[i].q, [...Q()[i].c, "Stop"]); };
  const begin = () => { talk = []; step = -1; d = {}; edit = ready = false; say("Hello! I'm Sarahlinda, the virtual assistant for " + biz.name + ".\n\nHow can I help you?", START); };
  function review() { step = -1; edit = false; ready = true; last = { ...d }; say("Your request is ready. Please check it:\n\n" + line(d) + "\n\nIt is not sent yet. Choose text or email, then press Send in that app. Nothing is booked until a person confirms.", ["SEND"]); }
  function answer(x) {
    const q = Q()[step];
    if (CARD.test(x)) { talk[talk.length - 1][1] = "(card number removed)"; return say("Please don't send card numbers here. Can you answer without it?"); }
    if (q.k === "phone" && !(x = phone(x))) return say("That number doesn't look complete. Please type 10 digits, like 954-555-0123.");
    if (q.k === "name" && !/\p{L}{2}/u.test(x)) return say("Please type your name.");
    if (q.k !== "notes" && x.length > 120) return say("Please use a shorter answer.");
    d[q.k] = x === "No, that's all" ? "None" : x;
    if (edit || step === Q().length - 1) return review();
    ask(step + 1);
  }
  function hear(x) {
    x = x.trim().slice(0, 300); if (!x) return;
    talk.push(["u", x]); const l = x.toLowerCase(), hit = (R.find(([, r]) => r.test(l)) || [])[0];
    if (l === "stop" && step >= 0) { d = {}; step = -1; edit = ready = false; return say("No problem. I cleared your answers. How else can I help?", START); }
    if (step >= 0) {
      if (hit && hit !== "quote" && !Q()[step].c.includes(x) && (/\?$/.test(l) || hit === "urgent" || /^(how much|talk to|speak)/.test(l))) return ask(step, A(hit).replace(OFFER, ""));
      return answer(x);
    }
    if (CARD.test(x)) { talk[talk.length - 1][1] = "(card number removed)"; return say("Please don't send card numbers here."); }
    if (ready) { const i = Q().findIndex((q) => q.l === x); if (i >= 0) { edit = true; return ask(i); } if (x === "Change something") return say("What would you like to change?", Q().map((q) => q.l)); }
    const next = ready ? ["SEND"] : START;
    if (ES.test(x)) return say(A("spanish"), next);
    if (!ready && (x === "Get a quote" || hit === "quote" || /^yes\b/.test(l))) return ask(0, "I'll ask a few short questions.");
    say(A({ Services: "services", Areas: "areas", Hours: "hours", "Talk to a person": "person" }[x] || (hit === "quote" ? "unknown" : hit) || "unknown"), next);
  }
  function sendChips() {
    const m = message(d), n = "+1" + biz.phone.replace(/\D/g, ""), out = [el("p", "", "By sending, you agree that " + biz.name + " may call or text you about this request.")];
    const link = (t, href, app, cls) => { const a = el("a", "btn " + cls, t); a.href = href; a.addEventListener("click", () => setTimeout(() => say("If your " + app + " app opened, press Send there. If it didn't open, tap Copy request and send it to " + (app === "email" ? biz.email : biz.phone) + "."), 300)); return a; };
    out.push(link("Text it", "sms:" + n + "?&body=" + encodeURIComponent(m), "text", "hot"));
    if (biz.email) out.push(link("Email it", "mailto:" + encodeURIComponent(biz.email).replace("%40", "@") + "?subject=" + encodeURIComponent("New cleaning request") + "&body=" + encodeURIComponent(m.replace(/\n/g, "\r\n")), "email", ""));
    out.push(btn("Copy request", () => { const bad = () => say("I couldn't copy it. Please press and hold the request above to copy it.");
      try { navigator.clipboard.writeText(m).then(() => say("Copied. Paste it into a text to " + biz.phone + (biz.email ? ", or an email to " + biz.email : "") + "."), bad); } catch (e) { bad(); } }));
    out.push(btn("Change something", () => hear("Change something")), btn("Clear my details", () => { last = null; begin(); }));
    return out;
  }
  function draw() {
    for (const v of ["set", "chat", "get"]) { $(v).hidden = v !== view; $("b-" + v).setAttribute("aria-pressed", v === view); }
    $("bn").textContent = biz.name;
    $("log").replaceChildren(...talk.map(([w, x]) => el("div", "m " + w, x)));
    $("chips").replaceChildren(...(chips[0] === "SEND" ? sendChips() : chips.map((x) => btn(x, () => hear(x)))));
    $("log").scrollTop = $("log").scrollHeight;
    $("from").textContent = last ? "This is the request you just wrote in the customer chat." : "A sample. Finish a customer chat to see your own request here.";
    $("sms").textContent = message(last || { service: biz.services[0], type: "Office", city: "Sunrise", size: "5,000 to 20,000", often: "Weekly", name: "Sample Customer", phone: "555-010-0123", notes: "After 18:00 is best" });
  }
  const fill = () => { for (const k of ["name", "phone", "email", "areas", "hours", "note"]) $("s-" + k).value = biz[k]; $("s-services").value = biz.services.join("\n"); };
  const show = (v) => { view = v; draw(); };
  for (const v of ["set", "chat", "get"]) $("b-" + v).addEventListener("click", () => show(v));
  $("over").addEventListener("click", () => { last = null; begin(); });
  $("f").addEventListener("submit", (e) => { e.preventDefault(); const v = $("t").value; $("t").value = ""; hear(v); });
  $("sf").addEventListener("submit", (e) => {
    e.preventDefault(); const g = (k) => $("s-" + k).value.trim(), p = phone(g("phone")), s = g("services").split("\n").map((x) => x.trim()).filter(Boolean).slice(0, 8), m = g("email");
    const bad = !g("name") ? "Add your business name." : !p ? "Add a 10-digit cell phone." : m && !/^[^\s@?&]+@[^\s@?&]+\.[^\s@?&]+$/.test(m) ? "Check the email address." : !s.length ? "Add at least one service." : "";
    $("msg").textContent = bad; if (bad) return;
    biz = { name: g("name"), phone: p, email: m, areas: g("areas"), hours: g("hours"), note: g("note"), services: s }; last = null; fill(); view = "chat"; begin();
  });
  fill(); begin();
}

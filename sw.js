// Offline shell for the installed app (home page). Never caches account data or API calls.
const CACHE = "wcia-app-v29";
const SHELL = ["/", "/app/app.css", "/app/app.js", "/app/time.js", "/app/api.js", "/app/owner.js", "/app/dash.js", "/app/i18n.js", "/app/learn.js", "/app/config.js", "/app/manifest.webmanifest", "/media/mark.svg", "/media/icon-180.png", "/media/icon-512.png"];

self.addEventListener("install", (e) => {
  e.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL)).then(() => self.skipWaiting()));
});
self.addEventListener("activate", (e) => {
  e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => k !== CACHE).map((k) => caches.delete(k)))).then(() => self.clients.claim()));
});
self.addEventListener("fetch", (e) => {
  const u = new URL(e.request.url);
  if (e.request.method !== "GET" || u.origin !== location.origin) return; // Supabase & fonts go straight to the network
  if (u.pathname.startsWith("/comercial") || u.pathname.startsWith("/media/photos")) return; // the commercial page is not part of the app
  // Network first so updates show right away; fall back to the cached shell when offline.
  e.respondWith(
    fetch(e.request).then((r) => {
      if (r.ok) { const copy = r.clone(); caches.open(CACHE).then((c) => c.put(e.request, copy)); }
      return r;
    }).catch(() => caches.match(e.request).then((r) => r || caches.match("/")))
  );
});

// Owner alerts. The push carries no data, so the text here is fixed and never shows a customer's details.
self.addEventListener("push", (e) => {
  e.waitUntil(self.registration.showNotification("WE CLEAN IT ALL", { body: "New request from Sarahlinda. Open your owner panel.", icon: "/media/icon-180.png", tag: "sarah", renotify: true }));
});
self.addEventListener("notificationclick", (e) => {
  e.notification.close();
  e.waitUntil(self.clients.matchAll({ type: "window" }).then((w) => (w.length ? w[0].focus() : self.clients.openWindow("/"))));
});

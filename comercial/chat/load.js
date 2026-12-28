// Loads the outside chat ONLY inside the sandboxed frame on /comercial/, where the origin is "null"
// and this site's saved sessions cannot be read. Opened as a normal page, it loads nothing.
(function () {
  "use strict";
  if (self.origin !== "null") { location.replace("/comercial/"); return; }
  var s = document.createElement("script");
  s.src = "https://charoncita-panel.onrender.com/w.js";
  s.setAttribute("data-b", "c4aa9fca-0ba0-4010-a9a0-b8a8e1e3e6de");
  s.defer = true;
  document.body.appendChild(s);
})();

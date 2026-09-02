/* ExamSaver landing — interactivity */
(function () {
  "use strict";

  /* ---- lucide icons ---- */
  function drawIcons() {
    if (window.lucide && typeof window.lucide.createIcons === "function") {
      window.lucide.createIcons();
    }
  }
  drawIcons();
  // redraw shortly after in case the CDN finished loading after first call
  window.addEventListener("load", drawIcons);

  /* ---- sticky nav state ---- */
  var nav = document.getElementById("nav");
  function onScroll() {
    if (window.scrollY > 24) nav.classList.add("scrolled");
    else nav.classList.remove("scrolled");
  }
  window.addEventListener("scroll", onScroll, { passive: true });
  onScroll();

  /* ---- scroll reveal (with hard fallback) ---- */
  var reveals = document.querySelectorAll(".reveal");
  function revealAll() { reveals.forEach(function (el) { el.classList.add("in"); }); }
  var ioFired = false;
  if ("IntersectionObserver" in window) {
    var io = new IntersectionObserver(function (entries) {
      ioFired = true;
      entries.forEach(function (e) {
        if (e.isIntersecting) {
          e.target.classList.add("in");
          io.unobserve(e.target);
        }
      });
    }, { threshold: 0.12, rootMargin: "0px 0px -8% 0px" });
    reveals.forEach(function (el) { io.observe(el); });
    // Safety net: if IO never delivers entries (some embed/render contexts
    // don't fire it), reveal everything so content is never stuck hidden.
    setTimeout(function () { if (!ioFired) revealAll(); }, 700);
    // Also catch the case where IO exists but stays silent past load.
    window.addEventListener("load", function () {
      setTimeout(function () { if (!ioFired) revealAll(); }, 400);
    });
  } else {
    revealAll();
  }

  /* ---- count-up stats ---- */
  function animateCount(el) {
    var target = parseFloat(el.getAttribute("data-count"));
    var decimals = parseInt(el.getAttribute("data-decimals") || "0", 10);
    var dur = 1500, start = null;
    function frame(ts) {
      if (!start) start = ts;
      var p = Math.min((ts - start) / dur, 1);
      var eased = 1 - Math.pow(1 - p, 3);
      var val = target * eased;
      el.textContent = decimals ? val.toFixed(decimals) : Math.round(val).toString();
      if (p < 1) requestAnimationFrame(frame);
      else el.textContent = decimals ? target.toFixed(decimals) : Math.round(target).toString();
    }
    requestAnimationFrame(frame);
  }
  function setFinal(el) {
    var target = parseFloat(el.getAttribute("data-count"));
    var decimals = parseInt(el.getAttribute("data-decimals") || "0", 10);
    el.textContent = decimals ? target.toFixed(decimals) : Math.round(target).toString();
  }
  var counts = document.querySelectorAll("[data-count]");
  var countFired = false;
  if ("IntersectionObserver" in window) {
    var cio = new IntersectionObserver(function (entries) {
      countFired = true;
      entries.forEach(function (e) {
        if (e.isIntersecting) { animateCount(e.target); cio.unobserve(e.target); }
      });
    }, { threshold: 0.5 });
    counts.forEach(function (el) { cio.observe(el); });
    // Fallback: if the observer never fires, set final values directly
    // (animateCount relies on rAF, which may also be stalled in that context).
    setTimeout(function () { if (!countFired) counts.forEach(setFinal); }, 900);
  } else {
    counts.forEach(animateCount);
  }

  /* ---- use-case tabs ---- */
  var caseTabs = document.querySelectorAll(".case-tab");
  var casePanels = document.querySelectorAll(".case-panel");
  caseTabs.forEach(function (tab) {
    tab.addEventListener("click", function () {
      var key = tab.getAttribute("data-case");
      caseTabs.forEach(function (t) { t.classList.toggle("active", t === tab); });
      casePanels.forEach(function (p) { p.classList.toggle("active", p.getAttribute("data-case") === key); });
    });
  });

  /* ---- demo tabs ---- */
  var tabs = document.querySelectorAll(".demo-tab");
  var panels = document.querySelectorAll(".demo-panel");
  tabs.forEach(function (tab) {
    tab.addEventListener("click", function () {
      var key = tab.getAttribute("data-panel");
      tabs.forEach(function (t) { t.classList.toggle("active", t === tab); });
      panels.forEach(function (p) { p.classList.toggle("active", p.getAttribute("data-panel") === key); });
      if (key === "summary") runSummary();
    });
  });

  /* ---- flashcard demo ---- */
  var cards = [
    { q: "What process do plants use to convert light into chemical energy?", a: "Photosynthesis — converting CO₂ and water into glucose and oxygen using sunlight." },
    { q: "What is the powerhouse of the cell?", a: "The mitochondria — it produces ATP, the cell's main energy currency." },
    { q: "Which molecule carries genetic information in cells?", a: "DNA (deoxyribonucleic acid), stored in the nucleus." },
    { q: "What is the basic structural unit of all living organisms?", a: "The cell — every living thing is made of one or more cells." }
  ];
  var fcIndex = 0;
  var flashcard = document.getElementById("flashcard");
  var fcQ = document.getElementById("fc-q");
  var fcA = document.getElementById("fc-a");
  var fcCount = document.getElementById("fc-count");

  function renderCard() {
    if (!flashcard) return;
    flashcard.classList.remove("flipped");
    // delay text swap until the flip-back is underway to avoid flicker
    setTimeout(function () {
      fcQ.textContent = cards[fcIndex].q;
      fcA.textContent = cards[fcIndex].a;
    }, 180);
    fcCount.textContent = (fcIndex + 1) + " / " + cards.length;
  }
  if (flashcard) {
    flashcard.addEventListener("click", function () {
      flashcard.classList.toggle("flipped");
    });
    document.getElementById("fc-next").addEventListener("click", function (e) {
      e.stopPropagation();
      fcIndex = (fcIndex + 1) % cards.length;
      renderCard();
    });
    document.getElementById("fc-prev").addEventListener("click", function (e) {
      e.stopPropagation();
      fcIndex = (fcIndex - 1 + cards.length) % cards.length;
      renderCard();
    });
    renderCard();
  }

  /* ---- mcq demo ---- */
  var mcqQuestions = [
    {
      q: "Which organelle is responsible for protein synthesis in a cell?",
      opts: [
        { t: "Golgi apparatus", c: false },
        { t: "Ribosome", c: true },
        { t: "Lysosome", c: false },
        { t: "Vacuole", c: false }
      ],
      why: "Ribosomes read mRNA and assemble amino acids into proteins."
    },
    {
      q: "What is the pH of a neutral solution at 25°C?",
      opts: [
        { t: "0", c: false },
        { t: "7", c: true },
        { t: "10", c: false },
        { t: "14", c: false }
      ],
      why: "At 25°C, pure water has equal H⁺ and OH⁻ concentrations, giving a pH of 7."
    },
    {
      q: "Which gas do plants release during photosynthesis?",
      opts: [
        { t: "Carbon dioxide", c: false },
        { t: "Nitrogen", c: false },
        { t: "Oxygen", c: true },
        { t: "Methane", c: false }
      ],
      why: "Water is split during the light reactions, releasing oxygen as a by-product."
    }
  ];
  var mcqIndex = 0;
  var mcq = document.getElementById("mcq");
  var mcqFeedback = document.getElementById("mcq-feedback");
  var mcqReset = document.getElementById("mcq-reset");
  var keys = ["A", "B", "C", "D"];

  function renderMCQ() {
    if (!mcq) return;
    var data = mcqQuestions[mcqIndex];
    mcq.querySelector(".mcq-q").textContent = data.q;
    var optsWrap = mcq.querySelector(".mcq-opts");
    optsWrap.innerHTML = "";
    data.opts.forEach(function (o, i) {
      var btn = document.createElement("button");
      btn.className = "mcq-opt";
      btn.setAttribute("data-correct", o.c ? "true" : "false");
      btn.innerHTML = '<span class="key">' + keys[i] + '</span> ' + o.t +
        ' <i data-lucide="' + (o.c ? "check" : "x") + '" class="res"></i>';
      btn.addEventListener("click", function () { answerMCQ(btn, data); });
      optsWrap.appendChild(btn);
    });
    mcqFeedback.classList.remove("show");
    mcqFeedback.innerHTML = "";
    mcqReset.classList.remove("show");
    drawIcons();
  }

  function answerMCQ(btn, data) {
    var opts = mcq.querySelectorAll(".mcq-opt");
    var isCorrect = btn.getAttribute("data-correct") === "true";
    opts.forEach(function (o) {
      o.classList.add("locked");
      if (o.getAttribute("data-correct") === "true") o.classList.add("correct");
      else if (o === btn) o.classList.add("wrong");
      else o.classList.add("dim");
    });
    mcqFeedback.innerHTML = isCorrect
      ? "<strong>Correct!</strong> " + data.why
      : "<strong>Not quite.</strong> " + data.why;
    mcqFeedback.classList.add("show");
    mcqReset.classList.add("show");
  }

  if (mcqReset) {
    mcqReset.addEventListener("click", function () {
      mcqIndex = (mcqIndex + 1) % mcqQuestions.length;
      renderMCQ();
    });
    renderMCQ();
  }

  /* ---- summary stagger ---- */
  function runSummary() {
    var pts = document.querySelectorAll(".sum-demo .sum-point");
    pts.forEach(function (p, i) {
      p.classList.remove("in");
      setTimeout(function () { p.classList.add("in"); }, 120 * i + 80);
    });
  }
  runSummary();

  /* ---- faq accordion ---- */
  var faqItems = document.querySelectorAll(".faq-item");
  faqItems.forEach(function (item) {
    var q = item.querySelector(".faq-q");
    var a = item.querySelector(".faq-a");
    q.addEventListener("click", function () {
      var isOpen = item.classList.contains("open");
      faqItems.forEach(function (other) {
        other.classList.remove("open");
        other.querySelector(".faq-a").style.maxHeight = null;
      });
      if (!isOpen) {
        item.classList.add("open");
        a.style.maxHeight = a.scrollHeight + "px";
      }
    });
  });

  /* ---- smooth nav offset for fixed header (anchor links) ---- */
  document.querySelectorAll('a[href^="#"]').forEach(function (link) {
    link.addEventListener("click", function (e) {
      var id = link.getAttribute("href");
      if (id === "#" || id === "#top") return;
      var target = document.querySelector(id);
      if (target) {
        e.preventDefault();
        var y = target.getBoundingClientRect().top + window.scrollY - 70;
        window.scrollTo({ top: y, behavior: "smooth" });
      }
    });
  });
})();

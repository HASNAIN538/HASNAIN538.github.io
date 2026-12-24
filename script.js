(function () {
  "use strict";

  document.documentElement.classList.add("js");

  const header = document.querySelector(".site-header");
  const nav = document.getElementById("nav");
  const navToggle = document.getElementById("navToggle");
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  const progress = document.createElement("div");
  progress.className = "scroll-progress";
  progress.setAttribute("aria-hidden", "true");
  document.body.prepend(progress);

  function updateProgress() {
    const scrollable = document.documentElement.scrollHeight - window.innerHeight;
    const ratio = scrollable > 0 ? Math.min(Math.max(window.scrollY / scrollable, 0), 1) : 0;
    progress.style.transform = "scaleX(" + ratio + ")";
  }

  function onScroll() {
    if (header) header.classList.toggle("scrolled", window.scrollY > 12);
    updateProgress();
  }
  onScroll();
  window.addEventListener("scroll", onScroll, { passive: true });
  window.addEventListener("resize", updateProgress);

  function closeNav() {
    if (!nav || !navToggle) return;
    nav.classList.remove("open");
    navToggle.setAttribute("aria-expanded", "false");
  }

  if (navToggle && nav) {
    navToggle.addEventListener("click", function () {
      const isOpen = nav.classList.toggle("open");
      navToggle.setAttribute("aria-expanded", String(isOpen));
    });

    nav.querySelectorAll("a").forEach(function (link) {
      link.addEventListener("click", closeNav);
    });

    document.addEventListener("click", function (event) {
      if (!nav.classList.contains("open")) return;
      if (nav.contains(event.target) || navToggle.contains(event.target)) return;
      closeNav();
    });

    document.addEventListener("keydown", function (event) {
      if (event.key === "Escape") closeNav();
    });
  }

  const revealEls = document.querySelectorAll(".reveal");
  if ("IntersectionObserver" in window && revealEls.length) {
    const groups = new Map();
    revealEls.forEach(function (el) {
      const parent = el.parentElement;
      const index = groups.get(parent) || 0;
      groups.set(parent, index + 1);
      el.style.transitionDelay = Math.min(index * 60, 300) + "ms";
    });

    const observer = new IntersectionObserver(
      function (entries) {
        entries.forEach(function (entry) {
          if (entry.isIntersecting) {
            entry.target.classList.add("in");
            observer.unobserve(entry.target);
          }
        });
      },
      { threshold: 0.12, rootMargin: "0px 0px -40px 0px" }
    );

    revealEls.forEach(function (el) {
      observer.observe(el);
    });
  } else {
    revealEls.forEach(function (el) {
      el.classList.add("in");
    });
  }

  const filterButtons = document.querySelectorAll(".filter-btn");
  const certCards = document.querySelectorAll("#certGrid .cert-card");

  filterButtons.forEach(function (button) {
    button.addEventListener("click", function () {
      const filter = button.dataset.filter;

      filterButtons.forEach(function (btn) {
        const active = btn === button;
        btn.classList.toggle("active", active);
        btn.setAttribute("aria-pressed", String(active));
      });

      certCards.forEach(function (card) {
        const show = filter === "all" || card.dataset.cat === filter;
        card.classList.toggle("is-hidden", !show);
        if (show) card.classList.add("in");
      });
    });
  });

  const copyBtn = document.getElementById("copyEmail");
  const toast = document.getElementById("toast");
  let toastTimer;

  function showToast(message) {
    if (!toast) return;
    toast.textContent = message;
    toast.classList.add("show");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () {
      toast.classList.remove("show");
    }, 2200);
  }

  function fallbackCopy(text) {
    const area = document.createElement("textarea");
    area.value = text;
    area.setAttribute("readonly", "");
    area.style.position = "fixed";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.select();
    try {
      document.execCommand("copy");
      showToast("Email copied to clipboard");
    } catch (error) {
      showToast("Email: " + text);
    }
    document.body.removeChild(area);
  }

  if (copyBtn) {
    copyBtn.addEventListener("click", function () {
      const email = copyBtn.dataset.email || "";
      if (navigator.clipboard && window.isSecureContext) {
        navigator.clipboard.writeText(email).then(
          function () {
            showToast("Email copied to clipboard");
          },
          function () {
            fallbackCopy(email);
          }
        );
      } else {
        fallbackCopy(email);
      }
    });
  }

  const counters = document.querySelectorAll(".hero-stats strong, .highlight-card strong");
  if (!reduceMotion && "IntersectionObserver" in window && counters.length) {
    counters.forEach(function (el) {
      const original = el.textContent.trim();
      const match = original.match(/^(\d+)(\D*)$/);
      if (!match) return;
      const target = parseInt(match[1], 10);
      const suffix = match[2] || "";
      if (!target) return;

      el.textContent = "0" + suffix;
      let started = false;

      function animateCount() {
        if (started) return;
        started = true;
        const duration = 1100;
        const start = performance.now();
        function frame(now) {
          const t = Math.min((now - start) / duration, 1);
          const eased = 1 - Math.pow(1 - t, 3);
          el.textContent = Math.round(target * eased) + suffix;
          if (t < 1) requestAnimationFrame(frame);
        }
        requestAnimationFrame(frame);
      }

      const counterObserver = new IntersectionObserver(
        function (entries) {
          entries.forEach(function (entry) {
            if (entry.isIntersecting) {
              animateCount();
              counterObserver.unobserve(el);
            }
          });
        },
        { threshold: 0.6 }
      );
      counterObserver.observe(el);
    });
  }

  if (!reduceMotion && window.matchMedia("(hover: hover)").matches) {
    const spotlightCards = document.querySelectorAll(
      ".teaser-card, .project-card, .blog-card, .framework-card, .info-card, .highlight-card, .expertise-card, .hobby-card, .report-card"
    );
    spotlightCards.forEach(function (card) {
      card.classList.add("spot");
      card.addEventListener("pointermove", function (event) {
        const rect = card.getBoundingClientRect();
        const x = ((event.clientX - rect.left) / rect.width) * 100;
        const y = ((event.clientY - rect.top) / rect.height) * 100;
        card.style.setProperty("--mx", x + "%");
        card.style.setProperty("--my", y + "%");
      });
      card.addEventListener("pointerleave", function () {
        card.style.removeProperty("--mx");
        card.style.removeProperty("--my");
      });
    });
  }

  const yearEl = document.getElementById("year");
  if (yearEl) yearEl.textContent = String(new Date().getFullYear());
})();

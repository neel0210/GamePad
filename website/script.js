(() => {
  // 1. 3.0s Pokédex Boot Splash
  const splash = document.getElementById("intro-splash");
  const skipBtn = document.getElementById("intro-skip");
  document.body.classList.add("is-splashing");

  const dismissSplash = () => {
    if (!splash || splash.classList.contains("is-done")) return;
    splash.classList.add("is-done");
    document.body.classList.remove("is-splashing");
  };

  const splashTimer = window.setTimeout(dismissSplash, 3000);
  if (skipBtn) {
    skipBtn.addEventListener("click", () => {
      window.clearTimeout(splashTimer);
      dismissSplash();
    });
  }

  // 2. Elemental Theme Switcher
  let activeElement = "fire";
  const elemButtons = document.querySelectorAll(".elem-btn");
  elemButtons.forEach((btn) => {
    btn.addEventListener("click", () => {
      const next = btn.dataset.elem || "fire";
      activeElement = next;
      document.documentElement.setAttribute("data-element", next);
      elemButtons.forEach((b) => b.classList.toggle("is-active", b === btn));
    });
  });

  // 3. Interactive Hero Device Stage
  const heroImg = document.getElementById("hero-screen-img");
  const heroLabel = document.getElementById("hero-screen-label");
  const deviceTabs = document.querySelectorAll(".device-tab");
  deviceTabs.forEach((tab) => {
    tab.addEventListener("click", () => {
      const src = tab.dataset.src;
      const label = tab.dataset.label;
      if (heroImg && src) {
        heroImg.style.opacity = "0.35";
        window.setTimeout(() => {
          heroImg.src = src;
          heroImg.alt = label || "PokePad Screenshot";
          heroImg.style.opacity = "1";
        }, 120);
      }
      if (heroLabel && label) heroLabel.textContent = label;
      deviceTabs.forEach((t) => t.classList.toggle("is-active", t === tab));
    });
  });

  // 4. Lightbox
  const lightbox = document.getElementById("lightbox");
  const lbImg = document.getElementById("lightbox-img");
  const lbCaption = document.getElementById("lightbox-caption");
  const lbClose = document.getElementById("lightbox-close");
  const heroZoomBtn = document.getElementById("hero-zoom-btn");

  const openLightbox = (src, caption) => {
    if (!lightbox || !lbImg || !lbCaption) return;
    lbImg.src = src;
    lbImg.alt = caption;
    lbCaption.textContent = caption;
    lightbox.classList.add("is-open");
  };

  const closeLightbox = () => {
    if (lightbox) lightbox.classList.remove("is-open");
  };

  if (heroZoomBtn && heroImg) {
    heroZoomBtn.addEventListener("click", () => {
      openLightbox(heroImg.getAttribute("src") || "", heroLabel ? heroLabel.textContent : "PokePad Remote");
    });
  }

  document.querySelectorAll(".shot-panel").forEach((panel) => {
    panel.addEventListener("click", () => {
      const src = panel.dataset.src || panel.querySelector("img")?.getAttribute("src") || "";
      const caption = panel.dataset.caption || panel.querySelector("h3")?.textContent || "";
      if (src) openLightbox(src, caption);
    });
  });

  if (lbClose) lbClose.addEventListener("click", closeLightbox);
  if (lightbox) {
    lightbox.addEventListener("click", (e) => {
      if (e.target === lightbox) closeLightbox();
    });
  }

  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape") {
      dismissSplash();
      closeLightbox();
    }
  });

  // 5. Tabbed Build Terminal
  const cmdMap = {
    studio: {
      title: "bash // build.py",
      code: `git clone https://github.com/neel0210/PokePad.git\ncd PokePad\npython build.py            # Launch PySide6 Dark Build & Release Studio`,
    },
    windows: {
      title: "pwsh // windows host",
      code: `git clone https://github.com/neel0210/PokePad.git\ncd PokePad\npython build.py --exe      # Run Rust tests + build pokepad-host.exe`,
    },
    mac: {
      title: "zsh // macos app + dmg",
      code: `git clone https://github.com/neel0210/PokePad.git\ncd PokePad/mac-host\nswift test\nbash scripts/build_dmg.sh  # Package PokePadHost.app & .dmg`,
    },
    android: {
      title: "bash // android apk",
      code: `git clone https://github.com/neel0210/PokePad.git\ncd PokePad\npython build.py --android  # Unit tests + assembleDebug APK\npython build.py --reinstall-apk  # Clean install via ADB`,
    },
  };

  const termTitle = document.getElementById("term-title");
  const cmdOutput = document.getElementById("cmd-output");
  const copyBtn = document.getElementById("copy-cmd-btn");
  document.querySelectorAll(".cmd-tab").forEach((btn) => {
    btn.addEventListener("click", () => {
      const key = btn.dataset.cmd || "studio";
      const entry = cmdMap[key];
      if (!entry) return;
      if (termTitle) termTitle.textContent = entry.title;
      if (cmdOutput) cmdOutput.textContent = entry.code;
      document.querySelectorAll(".cmd-tab").forEach((b) => b.classList.toggle("is-active", b === btn));
    });
  });

  if (copyBtn && cmdOutput) {
    copyBtn.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(cmdOutput.textContent || "");
        copyBtn.textContent = "Copied!";
        window.setTimeout(() => { copyBtn.textContent = "Copy"; }, 1600);
      } catch {
        copyBtn.textContent = "Copy failed";
      }
    });
  }

  // 6. Scroll Reveal
  const revealEls = document.querySelectorAll(".reveal");
  if ("IntersectionObserver" in window) {
    const observer = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (entry.isIntersecting) {
            entry.target.classList.add("is-visible");
            observer.unobserve(entry.target);
          }
        });
      },
      { threshold: 0.1 }
    );
    revealEls.forEach((el) => observer.observe(el));
  } else {
    revealEls.forEach((el) => el.classList.add("is-visible"));
  }

  // 7. Ambient Elemental Particle Engine
  const canvas = document.getElementById("elemental-canvas");
  if (!canvas || window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  const ctx = canvas.getContext("2d");
  if (!ctx) return;

  const palettes = {
    fire: ["rgba(239, 68, 68, 0.45)", "rgba(247, 181, 0, 0.35)"],
    water: ["rgba(56, 189, 248, 0.42)", "rgba(96, 165, 250, 0.32)"],
    electric: ["rgba(247, 181, 0, 0.5)", "rgba(253, 224, 71, 0.35)"],
    grass: ["rgba(34, 197, 94, 0.42)", "rgba(134, 239, 172, 0.3)"],
  };

  let w = 0;
  let h = 0;
  const resize = () => {
    w = canvas.width = window.innerWidth;
    h = canvas.height = window.innerHeight;
  };
  resize();
  window.addEventListener("resize", resize);

  const particles = Array.from({ length: 28 }, (_, i) => ({
    x: Math.random() * w,
    y: Math.random() * h,
    r: 1.3 + Math.random() * 2.2,
    vy: 0.25 + Math.random() * 0.55,
    vx: (Math.random() - 0.5) * 0.35,
    shade: i % 2,
  }));

  const tick = () => {
    ctx.clearRect(0, 0, w, h);
    const colors = palettes[activeElement] || palettes.fire;

    for (const p of particles) {
      if (activeElement === "fire") {
        p.y -= p.vy * 1.1;
        p.x += Math.sin(p.y * 0.02) * 0.25;
      } else if (activeElement === "water") {
        p.y += p.vy * 0.9;
        p.x += p.vx * 0.6;
      } else if (activeElement === "electric") {
        p.x += (Math.random() - 0.5) * 1.4;
        p.y += (Math.random() - 0.5) * 1.1;
      } else {
        p.y += p.vy * 0.55;
        p.x += Math.sin(p.y * 0.015) * 0.45;
      }

      if (p.y < -10) p.y = h + 10;
      if (p.y > h + 10) p.y = -10;
      if (p.x < -10) p.x = w + 10;
      if (p.x > w + 10) p.x = -10;

      ctx.beginPath();
      ctx.arc(p.x, p.y, p.r, 0, Math.PI * 2);
      ctx.fillStyle = colors[p.shade];
      ctx.fill();
    }
    window.requestAnimationFrame(tick);
  };
  window.requestAnimationFrame(tick);
})();

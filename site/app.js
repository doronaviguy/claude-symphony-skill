/* ==========================================================================
   linear-worker — Shared Interactive Script
   Powers theme toggle, clipboard copy, mobile nav, video chapters,
   multi-agent pairing configurator, and use-case filtering.
   Zero external dependencies; runs cleanly on both index.html and docs.html.
   ========================================================================== */

(function () {
  'use strict';

  /* ---------- 1. Theme Toggle ---------- */
  function initThemeToggle() {
    var root = document.documentElement;
    var buttons = document.querySelectorAll('[data-theme-toggle]');
    if (!buttons.length) return;

    function getTheme() {
      return root.getAttribute('data-theme') === 'light' ? 'light' : 'dark';
    }

    function applyTheme(theme) {
      root.setAttribute('data-theme', theme);
      try {
        localStorage.setItem('lw-theme', theme);
      } catch (e) {}
      buttons.forEach(function (btn) {
        btn.setAttribute('aria-pressed', theme === 'light' ? 'true' : 'false');
        btn.setAttribute('title', theme === 'light' ? 'Switch to dark theme' : 'Switch to light theme');
      });
    }

    applyTheme(getTheme());

    buttons.forEach(function (btn) {
      btn.addEventListener('click', function () {
        applyTheme(getTheme() === 'light' ? 'dark' : 'light');
      });
    });
  }

  /* ---------- 2. Mobile Navigation Drawer ---------- */
  function initMobileNav() {
    var toggle = document.querySelector('[data-nav-toggle]');
    var drawer = document.getElementById('mobile-nav');
    if (!toggle || !drawer) return;

    function setOpen(open) {
      drawer.classList.toggle('is-open', open);
      toggle.setAttribute('aria-expanded', open ? 'true' : 'false');
    }

    toggle.addEventListener('click', function () {
      setOpen(!drawer.classList.contains('is-open'));
    });

    drawer.querySelectorAll('a').forEach(function (link) {
      link.addEventListener('click', function () {
        setOpen(false);
      });
    });

    document.addEventListener('keydown', function (e) {
      if (e.key === 'Escape' && drawer.classList.contains('is-open')) {
        setOpen(false);
        toggle.focus();
      }
    });
  }

  /* ---------- 3. Copy-to-Clipboard (Buttons + Auto <pre><code>) ---------- */
  function copyText(text) {
    if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
      return navigator.clipboard.writeText(text).catch(function () {
        return fallbackCopy(text);
      });
    }
    return fallbackCopy(text);
  }

  function fallbackCopy(text) {
    return new Promise(function (resolve) {
      var ta = document.createElement('textarea');
      ta.value = text;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.top = '-9999px';
      document.body.appendChild(ta);
      ta.select();
      try {
        document.execCommand('copy');
      } catch (e) {}
      document.body.removeChild(ta);
      resolve();
    });
  }

  function flashCopied(btn) {
    var original = btn.dataset.origLabel || btn.textContent;
    btn.dataset.origLabel = original;
    btn.textContent = 'Copied ✓';
    btn.classList.add('is-copied');
    if (btn._copyTimer) clearTimeout(btn._copyTimer);
    btn._copyTimer = setTimeout(function () {
      btn.textContent = original;
      btn.classList.remove('is-copied');
    }, 1600);
  }

  function initCopyButtons() {
    /* Auto-attach copy buttons to every standalone <pre><code> block */
    document.querySelectorAll('pre > code').forEach(function (codeEl) {
      var pre = codeEl.parentElement;
      if (!pre || pre.closest('[data-no-auto-copy]') || pre.closest('.pre-wrap')) return;
      var wrap = document.createElement('div');
      wrap.className = 'pre-wrap';
      pre.parentNode.insertBefore(wrap, pre);
      wrap.appendChild(pre);

      var btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'copy-btn copy-btn--floating';
      btn.textContent = 'Copy';
      btn.setAttribute('aria-label', 'Copy code snippet');
      btn.addEventListener('click', function () {
        var text = (codeEl.textContent || '').replace(/\n$/, '');
        copyText(text).then(function () {
          flashCopied(btn);
        });
      });
      wrap.appendChild(btn);
    });

    /* Explicit [data-copy] and [data-copy-target] buttons */
    document.querySelectorAll('[data-copy], [data-copy-target]').forEach(function (btn) {
      btn.addEventListener('click', function () {
        var text = '';
        if (btn.hasAttribute('data-copy')) {
          text = btn.getAttribute('data-copy') || '';
        } else {
          var targetSel = btn.getAttribute('data-copy-target');
          var targetEl = targetSel ? document.querySelector(targetSel) : null;
          text = targetEl ? (targetEl.textContent || '').trim() : '';
        }
        if (!text) return;
        copyText(text).then(function () {
          flashCopied(btn);
        });
      });
    });
  }

  /* ---------- 4. Demo Video Chapter Jumper ---------- */
  function initVideoChapters() {
    var video = document.getElementById('demo-video');
    var buttons = Array.prototype.slice.call(document.querySelectorAll('[data-chapter]'));
    if (!video || !buttons.length) return;

    var chapters = buttons.map(function (btn) {
      return {
        btn: btn,
        time: parseFloat(btn.getAttribute('data-chapter')) || 0
      };
    });

    function setActive(activeBtn) {
      buttons.forEach(function (b) {
        b.classList.toggle('is-active', b === activeBtn);
      });
    }

    chapters.forEach(function (ch) {
      ch.btn.addEventListener('click', function () {
        setActive(ch.btn);
        var seekAndPlay = function () {
          try {
            video.currentTime = ch.time;
          } catch (e) {}
          var p = video.play();
          if (p && typeof p.catch === 'function') {
            p.catch(function () {});
          }
        };
        if (video.readyState >= 1) {
          seekAndPlay();
        } else {
          video.addEventListener('loadedmetadata', seekAndPlay, { once: true });
          video.load();
        }
      });
    });

    video.addEventListener('timeupdate', function () {
      var t = video.currentTime;
      var current = chapters[0];
      for (var i = 0; i < chapters.length; i++) {
        if (t >= chapters[i].time - 0.25) {
          current = chapters[i];
        }
      }
      if (current) setActive(current.btn);
    });
  }

  /* ---------- 5. Interactive Multi-Agent Pairing Studio ---------- */
  function initPairingStudio() {
    var root = document.getElementById('pairing-studio');
    if (!root) return;

    var AGENT_ORDER = ['claude', 'codex', 'antigravity', 'opencode', 'pi'];
    var AGENT_META = {
      claude: {
        name: 'Claude Code',
        cli: 'claude',
        reviewCmd: 'claude -p --permission-mode plan'
      },
      codex: {
        name: 'OpenAI Codex',
        cli: 'codex',
        reviewCmd: 'codex exec -s read-only -o <out> -'
      },
      antigravity: {
        name: 'Google Antigravity',
        cli: 'agy',
        reviewCmd: 'agy -p --mode plan --output-format text'
      },
      opencode: {
        name: 'OpenCode',
        cli: 'opencode',
        reviewCmd: 'opencode run'
      },
      pi: {
        name: 'Pi',
        cli: 'pi',
        reviewCmd: 'pi -p --no-session --no-tools'
      }
    };

    var state = {
      connected: ['claude', 'codex', 'antigravity'],
      builder: 'claude',
      reviewer: 'codex',
      autoFix: true
    };

    var toggleBtns = Array.prototype.slice.call(root.querySelectorAll('[data-studio-agent]'));
    var countEl = document.getElementById('studio-count');
    var builderSel = document.getElementById('studio-builder');
    var reviewerSel = document.getElementById('studio-reviewer');
    var autoFixBtn = document.getElementById('studio-autofix');
    var autoFixRow = document.getElementById('studio-autofix-row');
    var dispatchCmdEl = document.getElementById('studio-dispatch-cmd');
    var cmdCodeEl = document.getElementById('studio-cmd-code');
    var jsonCodeEl = document.getElementById('studio-json-code');

    function escapeHtml(str) {
      return str
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;');
    }

    function reconcileRoles() {
      /* Preserve canonical order */
      state.connected = AGENT_ORDER.filter(function (id) {
        return state.connected.indexOf(id) !== -1;
      });
      if (!state.connected.length) {
        state.connected = ['claude'];
      }
      if (state.connected.indexOf(state.builder) === -1) {
        state.builder = state.connected[0];
      }
      var others = state.connected.filter(function (id) {
        return id !== state.builder;
      });
      if (state.reviewer !== 'none') {
        if (others.length === 0) {
          state.reviewer = 'none';
        } else if (others.indexOf(state.reviewer) === -1) {
          state.reviewer = others[0];
        }
      }
    }

    function renderSelects() {
      builderSel.innerHTML = '';
      state.connected.forEach(function (id) {
        var opt = document.createElement('option');
        opt.value = id;
        opt.textContent = AGENT_META[id].name + ' (' + id + ')';
        if (id === state.builder) opt.selected = true;
        builderSel.appendChild(opt);
      });

      var others = state.connected.filter(function (id) {
        return id !== state.builder;
      });
      reviewerSel.innerHTML = '';
      others.forEach(function (id) {
        var opt = document.createElement('option');
        opt.value = id;
        opt.textContent = AGENT_META[id].name + ' (' + id + ')';
        if (id === state.reviewer) opt.selected = true;
        reviewerSel.appendChild(opt);
      });
      var noneOpt = document.createElement('option');
      noneOpt.value = 'none';
      noneOpt.textContent = others.length ? 'None (disable 2nd-model review)' : 'None (connect 2+ AIs to enable)';
      if (state.reviewer === 'none') noneOpt.selected = true;
      reviewerSel.appendChild(noneOpt);
    }

    function renderJsonHighlighted(obj) {
      var raw = JSON.stringify(obj, null, 2);
      return escapeHtml(raw).replace(
        /("(\\u[a-zA-Z0-9]{4}|\\[^u]|[^\\"])*"(\s*:)?|\b(true|false|null)\b|-?\d+(?:\.\d*)?(?:[eE][+-]?\d+)?)/g,
        function (match) {
          var cls = 'syn-n';
          if (/^"/.test(match)) {
            cls = /:$/.test(match) ? 'syn-k' : 'syn-s';
          } else if (/true|false|null/.test(match)) {
            cls = 'syn-b';
          }
          return '<span class="' + cls + '">' + match + '</span>';
        }
      );
    }

    function render() {
      reconcileRoles();

      toggleBtns.forEach(function (btn) {
        var id = btn.getAttribute('data-studio-agent');
        var active = state.connected.indexOf(id) !== -1;
        btn.classList.toggle('is-selected', active);
        btn.setAttribute('aria-pressed', active ? 'true' : 'false');
      });

      if (countEl) {
        countEl.textContent = state.connected.length + ' selected';
      }

      renderSelects();

      var reviewEnabled = state.reviewer !== 'none';
      var autoFixActive = reviewEnabled && state.autoFix;

      if (autoFixRow && autoFixBtn) {
        autoFixRow.classList.toggle('is-disabled', !reviewEnabled);
        autoFixBtn.disabled = !reviewEnabled;
        autoFixBtn.setAttribute('aria-checked', autoFixActive ? 'true' : 'false');
      }

      if (dispatchCmdEl) {
        dispatchCmdEl.textContent = reviewEnabled
          ? AGENT_META[state.reviewer].reviewCmd
          : 'Disabled — single-agent workflow';
      }

      /* Build setup.sh command */
      var cmdLines = [
        './.agents/skills/linear-worker/scripts/setup.sh \\',
        '  --agents ' + state.connected.join(',') + ' \\',
        '  --builder ' + state.builder + ' \\',
        '  --reviewer ' + state.reviewer + ' \\'
      ];
      if (reviewEnabled) {
        if (autoFixActive) {
          cmdLines.push('  --auto-fix \\');
          cmdLines.push('  --max-review-rounds 2 \\');
        } else {
          cmdLines.push('  --no-auto-fix \\');
        }
      }
      cmdLines.push('  --install-agents');

      if (cmdCodeEl) {
        cmdCodeEl.textContent = cmdLines.join('\n');
      }

      /* Build .linear-worker.json snippet */
      var configObj = {
        agents: {
          connected: state.connected,
          builder: state.builder,
          reviewer: reviewEnabled ? state.reviewer : null
        },
        review: {
          enabled: reviewEnabled,
          agent: reviewEnabled ? state.reviewer : '',
          model: '',
          autoFix: autoFixActive,
          maxRounds: 2,
          postToGithub: true,
          postToLinear: true
        }
      };

      if (jsonCodeEl) {
        jsonCodeEl.innerHTML = renderJsonHighlighted(configObj);
      }
    }

    toggleBtns.forEach(function (btn) {
      btn.addEventListener('click', function () {
        var id = btn.getAttribute('data-studio-agent');
        var idx = state.connected.indexOf(id);
        if (idx !== -1) {
          if (state.connected.length <= 1) return; /* Keep at least one agent */
          state.connected.splice(idx, 1);
        } else {
          var hadSingle = state.connected.length === 1 && state.reviewer === 'none';
          state.connected.push(id);
          if (hadSingle) {
            state.reviewer = id;
          }
        }
        render();
      });
    });

    builderSel.addEventListener('change', function () {
      var prevBuilder = state.builder;
      state.builder = builderSel.value;
      if (state.reviewer === state.builder) {
        state.reviewer = prevBuilder !== state.builder ? prevBuilder : 'none';
      }
      render();
    });

    reviewerSel.addEventListener('change', function () {
      state.reviewer = reviewerSel.value;
      render();
    });

    if (autoFixBtn) {
      autoFixBtn.addEventListener('click', function () {
        if (state.reviewer === 'none') return;
        state.autoFix = !state.autoFix;
        render();
      });
    }

    render();
  }

  /* ---------- 6. Use-Case Filter Tabs ---------- */
  function initUseCaseFilters() {
    var tabs = Array.prototype.slice.call(document.querySelectorAll('[data-filter]'));
    var grid = document.getElementById('usecase-grid');
    if (!tabs.length || !grid) return;

    var cards = Array.prototype.slice.call(grid.querySelectorAll('.usecase-card'));

    tabs.forEach(function (tab) {
      tab.addEventListener('click', function () {
        var filter = tab.getAttribute('data-filter') || 'all';
        tabs.forEach(function (t) {
          var active = t === tab;
          t.classList.toggle('is-active', active);
          t.setAttribute('aria-selected', active ? 'true' : 'false');
        });
        cards.forEach(function (card) {
          var cat = card.getAttribute('data-category');
          card.hidden = filter !== 'all' && cat !== filter;
        });
      });
    });
  }

  /* ---------- 7. Plugin Store Install Switcher ---------- */
  function initStoreTabs() {
    var tabs = Array.prototype.slice.call(document.querySelectorAll('.store-tab[data-store-cmd]'));
    var cmdEl = document.getElementById('store-install-cmd');
    var promptEl = document.getElementById('store-prompt-sym');
    var copyBtn = document.getElementById('store-copy-btn');
    if (!tabs.length || !cmdEl || !copyBtn) return;

    tabs.forEach(function (tab) {
      tab.addEventListener('click', function () {
        var cmd = tab.getAttribute('data-store-cmd') || '';
        var sym = tab.getAttribute('data-store-prompt') || '$';
        tabs.forEach(function (t) {
          var active = t === tab;
          t.classList.toggle('is-active', active);
          t.setAttribute('aria-selected', active ? 'true' : 'false');
        });
        cmdEl.textContent = cmd;
        if (promptEl) promptEl.textContent = sym;
        copyBtn.setAttribute('data-copy', cmd);
      });
    });
  }

  /* ---------- Boot ---------- */
  function boot() {
    initThemeToggle();
    initMobileNav();
    initStoreTabs();
    initCopyButtons();
    initVideoChapters();
    initPairingStudio();
    initUseCaseFilters();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot);
  } else {
    boot();
  }
})();

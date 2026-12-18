(() => {
  const root = document.querySelector("[data-statistics-demo]");
  if (!root) {
    return;
  }

  const periodButtons = Array.from(root.querySelectorAll("[data-stats-period]"));
  const windowButtons = Array.from(root.querySelectorAll("[data-stats-window]"));
  const recordingButton = root.querySelector("[data-stats-recording]");
  const exportButton = root.querySelector("[data-statistics-export]");
  const clearButton = root.querySelector("[data-stats-clear]");
  const liveReadout = root.querySelector("[data-stats-live-readout]");

  const PERIOD_CONFIG = {
    "24h": {
      startLabel: "24h ago",
      slotLabels: [
        "00:00–02:00", "02:00–04:00", "04:00–06:00", "06:00–08:00",
        "08:00–10:00", "10:00–12:00", "12:00–14:00", "14:00–16:00",
        "16:00–18:00", "18:00–20:00", "20:00–22:00", "22:00–00:00"
      ]
    },
    "7d": {
      startLabel: "7d ago",
      slotLabels: [
        "6d ago", "5d ago", "4d ago", "3d ago", "2d ago", "Yesterday", "Today"
      ]
    },
    "30d": {
      startLabel: "30d ago",
      slotLabels: [
        "Day 2", "Day 4", "Day 6", "Day 8", "Day 10",
        "Day 12", "Day 14", "Day 16", "Day 18", "Day 20",
        "Day 22", "Day 24", "Day 26", "Day 28", "Today"
      ]
    }
  };

  // Sample realistic metrics matching CompactProviderStatsCard in UsageHistory.swift
  const DATA = {
    codex: {
      name: "Codex",
      accent: "#5D73FF",
      periods: {
        "24h": {
          session: {
            chip: "Weekly",
            status: "Depleted",
            depleted: true,
            metrics: [
              { value: "33.9M", label: "TOKENS" },
              { value: "0%", label: "OF WEEKLY CAP" },
              { value: "Idle", label: "PACE" }
            ],
            context: "182K out · 31.4M cached · 9 chats",
            buckets: [0, 0, 0, 14, 28, 12, 0, 0, 0, 18, 9, 0],
            bucketDetails: [
              "Idle", "Idle", "Idle", "6.2M tok", "12.4M tok", "4.8M tok",
              "Idle", "Idle", "Idle", "7.1M tok", "3.4M tok", "Idle"
            ]
          },
          weekly: {
            chip: null,
            status: "Depleted",
            depleted: true,
            metrics: [
              { value: "33.9M", label: "TOKENS" },
              { value: "0%", label: "OF WEEKLY CAP" },
              { value: "Idle", label: "PACE" }
            ],
            context: "182K out · 31.4M cached · 9 chats",
            buckets: [0, 0, 0, 14, 28, 12, 0, 0, 0, 18, 9, 0],
            bucketDetails: [
              "Idle", "Idle", "Idle", "6.2M tok", "12.4M tok", "4.8M tok",
              "Idle", "Idle", "Idle", "7.1M tok", "3.4M tok", "Idle"
            ]
          }
        },
        "7d": {
          session: {
            chip: "Weekly",
            status: "Depleted",
            depleted: true,
            metrics: [
              { value: "214M", label: "TOKENS" },
              { value: "100%", label: "OF WEEKLY CAP" },
              { value: "1", label: "RESETS" }
            ],
            context: "1.1M out · 198M cached · 34 chats",
            buckets: [45, 72, 60, 88, 100, 35, 18],
            bucketDetails: [
              "24.1M tok", "38.5M tok", "31.0M tok", "49.8M tok", "54.2M tok", "11.2M tok", "5.2M tok"
            ]
          },
          weekly: {
            chip: null,
            status: "Depleted",
            depleted: true,
            metrics: [
              { value: "214M", label: "TOKENS" },
              { value: "100%", label: "OF WEEKLY CAP" },
              { value: "1", label: "RESETS" }
            ],
            context: "1.1M out · 198M cached · 34 chats",
            buckets: [45, 72, 60, 88, 100, 35, 18],
            bucketDetails: [
              "24.1M tok", "38.5M tok", "31.0M tok", "49.8M tok", "54.2M tok", "11.2M tok", "5.2M tok"
            ]
          }
        },
        "30d": {
          session: {
            chip: "Weekly",
            status: "Depleted",
            depleted: true,
            metrics: [
              { value: "842M", label: "TOKENS" },
              { value: "3.4×", label: "WEEKLY QUOTAS" },
              { value: "4", label: "RESETS" }
            ],
            context: "4.6M out · 790M cached · 118 chats",
            buckets: [42, 68, 84, 52, 0, 74, 92, 61, 48, 85, 79, 34, 65, 90, 22],
            bucketDetails: [
              "44M tok", "68M tok", "86M tok", "51M tok", "Idle",
              "73M tok", "95M tok", "62M tok", "47M tok", "88M tok",
              "79M tok", "33M tok", "64M tok", "91M tok", "19M tok"
            ]
          },
          weekly: {
            chip: null,
            status: "Depleted",
            depleted: true,
            metrics: [
              { value: "842M", label: "TOKENS" },
              { value: "3.4×", label: "WEEKLY QUOTAS" },
              { value: "4", label: "RESETS" }
            ],
            context: "4.6M out · 790M cached · 118 chats",
            buckets: [42, 68, 84, 52, 0, 74, 92, 61, 48, 85, 79, 34, 65, 90, 22],
            bucketDetails: [
              "44M tok", "68M tok", "86M tok", "51M tok", "Idle",
              "73M tok", "95M tok", "62M tok", "47M tok", "88M tok",
              "79M tok", "33M tok", "64M tok", "91M tok", "19M tok"
            ]
          }
        }
      }
    },
    claude: {
      name: "Claude",
      accent: "#D97757",
      periods: {
        "24h": {
          session: {
            chip: null,
            status: "54% left",
            depleted: false,
            metrics: [
              { value: "508M", label: "TOKENS" },
              { value: "1.8×", label: "5H QUOTAS" },
              { value: "2", label: "RESETS" }
            ],
            context: "414K out · 480M cached · 41 chats",
            buckets: [0, 18, 42, 85, 64, 0, 0, 94, 72, 48, 22, 68],
            bucketDetails: [
              "Idle", "-18% of 5h", "-34% of 5h", "-68% of 5h", "-44% of 5h", "Idle",
              "Idle", "-76% of 5h", "-52% of 5h", "-31% of 5h", "-14% of 5h", "-46% of 5h"
            ]
          },
          weekly: {
            chip: null,
            status: "64% left",
            depleted: false,
            metrics: [
              { value: "508M", label: "TOKENS" },
              { value: "24%", label: "OF WEEKLY CAP" },
              { value: "On track", label: "RUNWAY" }
            ],
            context: "414K out · 480M cached · 41 chats",
            buckets: [0, 8, 16, 38, 28, 0, 0, 44, 30, 22, 10, 29],
            bucketDetails: [
              "Idle", "-1% of weekly", "-2% of weekly", "-5% of weekly", "-3% of weekly", "Idle",
              "Idle", "-6% of weekly", "-3% of weekly", "-2% of weekly", "-1% of weekly", "-3% of weekly"
            ]
          }
        },
        "7d": {
          session: {
            chip: null,
            status: "54% left",
            depleted: false,
            metrics: [
              { value: "2.4B", label: "TOKENS" },
              { value: "7.2×", label: "5H QUOTAS" },
              { value: "9", label: "RESETS" }
            ],
            context: "1.9M out · 2.2B cached · 164 chats",
            buckets: [64, 88, 52, 95, 78, 44, 82],
            bucketDetails: [
              "-86% of 5h", "-124% of 5h", "-68% of 5h", "-142% of 5h", "-108% of 5h", "-58% of 5h", "-134% of 5h"
            ]
          },
          weekly: {
            chip: null,
            status: "64% left",
            depleted: false,
            metrics: [
              { value: "2.4B", label: "TOKENS" },
              { value: "82%", label: "OF WEEKLY CAP" },
              { value: "1", label: "RESETS" }
            ],
            context: "1.9M out · 2.2B cached · 164 chats",
            buckets: [44, 62, 38, 76, 54, 30, 68],
            bucketDetails: [
              "-12% of weekly", "-16% of weekly", "-9% of weekly", "-18% of weekly", "-13% of weekly", "-6% of weekly", "-8% of weekly"
            ]
          }
        },
        "30d": {
          session: {
            chip: null,
            status: "54% left",
            depleted: false,
            metrics: [
              { value: "9.8B", label: "TOKENS" },
              { value: "29.5×", label: "5H QUOTAS" },
              { value: "27", label: "RESETS" }
            ],
            context: "8.2M out · 9.1B cached · 612 chats",
            buckets: [72, 48, 86, 60, 92, 0, 64, 88, 76, 42, 0, 84, 58, 96, 80],
            bucketDetails: [
              "-190% of 5h", "-120% of 5h", "-240% of 5h", "-155% of 5h", "-260% of 5h",
              "Idle", "-165% of 5h", "-230% of 5h", "-198% of 5h", "-110% of 5h",
              "Idle", "-220% of 5h", "-145% of 5h", "-280% of 5h", "-202% of 5h"
            ]
          },
          weekly: {
            chip: null,
            status: "64% left",
            depleted: false,
            metrics: [
              { value: "9.8B", label: "TOKENS" },
              { value: "3.2×", label: "WEEKLY QUOTAS" },
              { value: "4", label: "RESETS" }
            ],
            context: "8.2M out · 9.1B cached · 612 chats",
            buckets: [52, 44, 70, 58, 84, 0, 48, 72, 66, 36, 0, 68, 49, 86, 62],
            bucketDetails: [
              "-24% of weekly", "-19% of weekly", "-31% of weekly", "-26% of weekly", "-38% of weekly",
              "Idle", "-21% of weekly", "-32% of weekly", "-29% of weekly", "-15% of weekly",
              "Idle", "-30% of weekly", "-22% of weekly", "-39% of weekly", "-27% of weekly"
            ]
          }
        }
      }
    },
    antigravity: {
      name: "Antigravity",
      accent: "#2DBE82",
      periods: {
        "24h": {
          session: {
            chip: null,
            status: "77% left",
            depleted: false,
            metrics: [
              { value: "5", label: "CHATS" },
              { value: "23%", label: "OF 5H CAP" },
              { value: "~14h", label: "RUNWAY" }
            ],
            context: "5 local chats · 5%/h · quota-only",
            buckets: [0, 0, 0, 26, 0, 18, 0, 0, 42, 0, 14, 32],
            bucketDetails: [
              "No data", "No data", "No data", "-6% of 5h", "Idle", "-4% of 5h",
              "No data", "No data", "-8% of 5h", "Idle", "-2% of 5h", "-3% of 5h"
            ]
          },
          weekly: {
            chip: null,
            status: "82% left",
            depleted: false,
            metrics: [
              { value: "5", label: "CHATS" },
              { value: "6%", label: "OF WEEKLY CAP" },
              { value: "On track", label: "RUNWAY" }
            ],
            context: "5 local chats · <1%/h · quota-only",
            buckets: [0, 0, 0, 18, 0, 12, 0, 0, 24, 0, 10, 20],
            bucketDetails: [
              "No data", "No data", "No data", "-1% of weekly", "Idle", "-1% of weekly",
              "No data", "No data", "-2% of weekly", "Idle", "-1% of weekly", "-1% of weekly"
            ]
          }
        },
        "7d": {
          session: {
            chip: null,
            status: "77% left",
            depleted: false,
            metrics: [
              { value: "19", label: "CHATS" },
              { value: "84%", label: "OF 5H CAP" },
              { value: "2", label: "RESETS" }
            ],
            context: "19 local chats · 0.3×/d · quota-only",
            buckets: [24, 0, 48, 32, 0, 62, 36],
            bucketDetails: [
              "-12% of 5h", "Idle", "-22% of 5h", "-14% of 5h", "Idle", "-24% of 5h", "-12% of 5h"
            ]
          },
          weekly: {
            chip: null,
            status: "82% left",
            depleted: false,
            metrics: [
              { value: "19", label: "CHATS" },
              { value: "18%", label: "OF WEEKLY CAP" },
              { value: "82%", label: "LOWEST" }
            ],
            context: "19 local chats · 0.1×/d · quota-only",
            buckets: [16, 0, 34, 22, 0, 40, 24],
            bucketDetails: [
              "-2% of weekly", "Idle", "-5% of weekly", "-3% of weekly", "Idle", "-5% of weekly", "-3% of weekly"
            ]
          }
        },
        "30d": {
          session: {
            chip: null,
            status: "77% left",
            depleted: false,
            metrics: [
              { value: "68", label: "CHATS" },
              { value: "2.2×", label: "5H QUOTAS" },
              { value: "5", label: "RESETS" }
            ],
            context: "68 local chats · 0.2×/d · quota-only",
            buckets: [48, 0, 0, 0, 74, 0, 34, 0, 0, 52, 0, 0, 26, 0, 38],
            bucketDetails: [
              "-38% of 5h", "Idle", "Idle", "Idle", "-62% of 5h",
              "Idle", "-24% of 5h", "Idle", "Idle", "-42% of 5h",
              "Idle", "Idle", "-18% of 5h", "Idle", "-36% of 5h"
            ]
          },
          weekly: {
            chip: null,
            status: "82% left",
            depleted: false,
            metrics: [
              { value: "68", label: "CHATS" },
              { value: "44%", label: "OF WEEKLY CAP" },
              { value: "1", label: "RESETS" }
            ],
            context: "68 local chats · 0.1×/d · quota-only",
            buckets: [32, 0, 0, 0, 50, 0, 24, 0, 0, 38, 0, 0, 18, 0, 26],
            bucketDetails: [
              "-8% of weekly", "Idle", "Idle", "Idle", "-14% of weekly",
              "Idle", "-5% of weekly", "Idle", "Idle", "-9% of weekly",
              "Idle", "Idle", "-3% of weekly", "Idle", "-5% of weekly"
            ]
          }
        }
      }
    }
  };

  let state = {
    period: "24h",
    window: "session",
    recording: true,
    pinnedSlot: null, // { providerId, index }
    clearArmed: false
  };

  let clearTimer = null;

  function setStatusMessage(text) {
    if (liveReadout) {
      liveReadout.textContent = text;
    }
  }

  function renderCard(providerId) {
    const card = root.querySelector(`[data-stats-provider="${providerId}"]`);
    if (!card) return;

    const provider = DATA[providerId];
    const periodConfig = PERIOD_CONFIG[state.period];
    const snapshot = provider.periods[state.period][state.window];

    const chipEl = card.querySelector("[data-stats-chip]");
    if (chipEl) {
      if (snapshot.chip) {
        chipEl.textContent = snapshot.chip;
        chipEl.hidden = false;
      } else {
        chipEl.hidden = true;
      }
    }

    const statusEl = card.querySelector("[data-stats-status]");
    if (statusEl) {
      statusEl.dataset.defaultStatus = snapshot.status;
      statusEl.dataset.depleted = snapshot.depleted ? "true" : "false";
      statusEl.textContent = snapshot.status;
      statusEl.classList.toggle("is-hovering", false);
      statusEl.classList.toggle("is-depleted", snapshot.depleted);
    }

    const metricEls = card.querySelectorAll("[data-stats-metric]");
    snapshot.metrics.forEach((metric, index) => {
      const cell = metricEls[index];
      if (!cell) return;
      const val = cell.querySelector("strong");
      const lbl = cell.querySelector("span");
      if (val) val.textContent = metric.value;
      if (lbl) lbl.textContent = metric.label;
    });

    const contextEl = card.querySelector("[data-stats-context]");
    if (contextEl) {
      contextEl.textContent = snapshot.context;
    }

    const startAxisEl = card.querySelector("[data-stats-axis-start]");
    if (startAxisEl) {
      startAxisEl.textContent = periodConfig.startLabel;
    }

    const barsEl = card.querySelector("[data-stats-bars]");
    if (barsEl) {
      barsEl.replaceChildren();
      snapshot.buckets.forEach((value, idx) => {
        const slotTime = periodConfig.slotLabels[idx] || `Slot ${idx + 1}`;
        const detail = snapshot.bucketDetails[idx] || (value > 0 ? `${value}%` : "Idle");
        const slotHoverLabel = `${detail} · ${slotTime}`;

        const button = document.createElement("button");
        button.type = "button";
        button.className = "stats-bar-slot";
        button.dataset.slotIndex = String(idx);
        button.setAttribute("aria-label", `${provider.name} (${slotTime}): ${detail}`);
        button.setAttribute("aria-pressed", "false");

        if (value > 0) {
          button.classList.add("has-burn");
          const fill = document.createElement("span");
          fill.className = "stats-bar-fill";
          const pct = Math.max(value, 18);
          fill.style.setProperty("--bar-height", `${pct}%`);
          button.appendChild(fill);
        } else if (detail === "Idle") {
          button.classList.add("is-idle");
        }

        const showSlot = () => {
          if (statusEl) {
            statusEl.textContent = slotHoverLabel;
            statusEl.classList.add("is-hovering");
            statusEl.classList.remove("is-depleted");
          }
          setStatusMessage(`${provider.name} · ${slotHoverLabel}`);
        };

        const hideSlot = () => {
          if (state.pinnedSlot && state.pinnedSlot.providerId === providerId && state.pinnedSlot.index === idx) {
            return;
          }
          if (statusEl) {
            statusEl.textContent = statusEl.dataset.defaultStatus || snapshot.status;
            statusEl.classList.remove("is-hovering");
            statusEl.classList.toggle("is-depleted", snapshot.depleted);
          }
        };

        button.addEventListener("mouseenter", showSlot);
        button.addEventListener("focus", showSlot);
        button.addEventListener("mouseleave", hideSlot);
        button.addEventListener("blur", hideSlot);
        button.addEventListener("click", () => {
          const isAlreadyPinned =
            state.pinnedSlot &&
            state.pinnedSlot.providerId === providerId &&
            state.pinnedSlot.index === idx;

          root.querySelectorAll(".stats-bar-slot[aria-pressed='true']").forEach((el) => {
            el.setAttribute("aria-pressed", "false");
          });

          if (isAlreadyPinned) {
            state.pinnedSlot = null;
            hideSlot();
            setStatusMessage("Hover or select any bar slot in the popover to inspect burn activity.");
            return;
          }

          state.pinnedSlot = { providerId, index: idx };
          button.setAttribute("aria-pressed", "true");
          renderAllStatusDefaults(providerId);
          showSlot();
        });

        barsEl.appendChild(button);
      });
    }
  }

  function renderAllStatusDefaults(exceptProviderId = null) {
    Object.keys(DATA).forEach((id) => {
      if (id === exceptProviderId) return;
      const card = root.querySelector(`[data-stats-provider="${id}"]`);
      const statusEl = card?.querySelector("[data-stats-status]");
      if (!statusEl) return;
      statusEl.textContent = statusEl.dataset.defaultStatus || "";
      statusEl.classList.remove("is-hovering");
      statusEl.classList.toggle("is-depleted", statusEl.dataset.depleted === "true");
    });
  }

  function render() {
    state.pinnedSlot = null;
    periodButtons.forEach((btn) => {
      btn.setAttribute("aria-pressed", String(btn.dataset.statsPeriod === state.period));
    });
    windowButtons.forEach((btn) => {
      btn.setAttribute("aria-pressed", String(btn.dataset.statsWindow === state.window));
    });

    Object.keys(DATA).forEach(renderCard);
  }

  periodButtons.forEach((btn) => {
    btn.addEventListener("click", () => {
      const next = btn.dataset.statsPeriod;
      if (!next || next === state.period) return;
      state.period = next;
      render();
      setStatusMessage(`Viewing ${next} local usage stats (${state.window} window).`);
    });
  });

  windowButtons.forEach((btn) => {
    btn.addEventListener("click", () => {
      const next = btn.dataset.statsWindow;
      if (!next || next === state.window) return;
      state.window = next;
      render();
      setStatusMessage(`Switched quota window to ${next === "session" ? "Session (5h)" : "Weekly"}.`);
    });
  });

  if (recordingButton) {
    recordingButton.addEventListener("click", () => {
      state.recording = !state.recording;
      recordingButton.setAttribute("aria-pressed", String(state.recording));
      const label = recordingButton.querySelector("span:last-child");
      if (label) {
        label.textContent = state.recording ? "Recording" : "Paused";
      }
      setStatusMessage(
        state.recording
          ? "Local recording active: observations saved every 5 minutes on your Mac."
          : "Local recording paused. Existing 30-day telemetry stays intact."
      );
    });
  }

  if (clearButton) {
    clearButton.addEventListener("click", () => {
      if (!state.clearArmed) {
        state.clearArmed = true;
        clearButton.textContent = "Confirm?";
        clearButton.classList.add("is-confirm");
        setStatusMessage("Two-step Clear prevents accidental deletion in the real app.");
        clearTimeout(clearTimer);
        clearTimer = window.setTimeout(() => {
          state.clearArmed = false;
          clearButton.textContent = "Clear";
          clearButton.classList.remove("is-confirm");
        }, 3000);
        return;
      }

      clearTimeout(clearTimer);
      state.clearArmed = false;
      clearButton.textContent = "Clear";
      clearButton.classList.remove("is-confirm");
      setStatusMessage("Sample preview kept intact — in the app, this wipes saved 30-day observations.");
    });
  }

  if (exportButton) {
    exportButton.addEventListener("click", () => {
      const rows = [
        "timestamp,provider,session_remaining,weekly_remaining",
        "2026-12-18T10:00:00Z,codex,,0",
        "2026-12-18T10:00:00Z,claude,54,64",
        "2026-12-18T10:00:00Z,antigravity,77,82"
      ];
      const blob = new Blob([rows.join("\n")], { type: "text/csv;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const link = document.createElement("a");
      link.href = url;
      link.download = `limit-bar-usage-stats-${state.period}.csv`;
      document.body.appendChild(link);
      link.click();
      link.remove();
      URL.revokeObjectURL(url);
      setStatusMessage("Exported sample usage-history CSV.");
    });
  }

  render();
})();

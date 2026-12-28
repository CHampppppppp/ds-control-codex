// DS Control (PICK-EGO): drawing pick on the page: a dot per element, a ring on the selection, dashed rings on
// candidates, the key-hint bar, the Agent's bubble and the queued banner. Not part of upstream Vimium.
//
// All of it lives in one closed shadow root (`[data-ds-gamepad]`) that page styles cannot reach and that never takes
// pointer input; reading skips it.

// KEY-ICONS: the App sends a hint's key as the controller key that does it now (`cross`, `square`…), and the bar draws
// that key's icon from the App's preset set (ui/public/input-icons/playstation/playstation_button_color_<key>.svg; the
// paths are copied here and pinned by tests/ds_pick_overlay_icons.test.js). Any other key is drawn as text.
const DsPadIcons = {
  cross: "M22.8 20 L20 22.8 29.2 32 20 41.2 22.8 44 32 34.8 41.2 44 44 41.2 34.8 32 44 22.8 41.2 20 32 29.2 22.8 20 M56 32 Q56 42 48.95 48.95 42 56 32 56 22.05 56 15 48.95 8 42 8 32 8 22.05 15 15 22.05 8 32 8 42 8 48.95 15 56 22.05 56 32",
  circle: "M37.7 26.35 Q40 28.65 40 32 40 35.35 37.7 37.7 35.35 40 32 40 28.7 40 26.4 37.7 L26.35 37.65 Q24 35.3 24 32 24 28.7 26.35 26.35 L26.4 26.35 Q28.7 24 32 24 35.35 24 37.7 26.35 M44 32 Q44 27 40.5 23.5 37 20 32 20 27.05 20 23.55 23.5 20 27 20 32 20 37 23.55 40.5 27.05 44 32 44 37 44 40.5 40.5 44 37 44 32 M56 32 Q56 42 48.95 48.95 42 56 32 56 22.05 56 15 48.95 8 42 8 32 8 22.05 15 15 22.05 8 32 8 42 8 48.95 15 56 22.05 56 32",
  square: "M56 32 Q56 42 48.95 48.95 42 56 32 56 22.05 56 15 48.95 8 42 8 32 8 22.05 15 15 22.05 8 32 8 42 8 48.95 15 56 22.05 56 32 M20 20 L20 44 44 44 44 20 20 20 M24 40 L24 24 40 24 40 40 24 40",
  triangle: "M56 32 Q56 42 48.95 48.95 42 56 32 56 22.05 56 15 48.95 8 42 8 32 8 22.05 15 15 22.05 8 32 8 42 8 48.95 15 56 22.05 56 32 M46 42 L32 18 18 42 46 42 M32 25.95 L39.05 38 25 38 32 25.95",
};

const DsPickOverlay = {
  create({ doc = globalThis.document, core = globalThis.DsGamepadCore, viewport }) {
    let overlay = null;

    const placeBubble = (bw, bh, target, vw, vh, gap = 12, margin = 12) => {
      const minX = margin;
      const minY = margin;
      const maxX = Math.max(minX, vw - margin - bw);
      const maxY = Math.max(minY, vh - margin - bh);
      const clamp = (x, y) => ({
        left: Math.max(minX, Math.min(maxX, x)),
        top: Math.max(minY, Math.min(maxY, y)),
      });
      if (!target) {
        return clamp((vw - bw) / 2, vh - 16 - 40 - gap - bh);
      }
      const midX = target.left + target.width / 2;
      const midY = target.top + target.height / 2;
      if (target.top - gap - bh >= minY) return clamp(midX - bw / 2, target.top - gap - bh);
      if (target.top + target.height + gap + bh <= vh - margin) return clamp(midX - bw / 2, target.top + target.height + gap);
      if (target.left + target.width + gap + bw <= vw - margin) return clamp(target.left + target.width + gap, midY - bh / 2);
      if (target.left - gap - bw >= minX) return clamp(target.left - gap - bw, midY - bh / 2);
      const roomAbove = target.top - minY;
      const roomBelow = vh - margin - (target.top + target.height);
      if (roomAbove > roomBelow) return clamp(midX - bw / 2, target.top - gap - bh);
      return clamp(midX - bw / 2, target.top + target.height + gap);
    };

    // DS Control (GO-6): the drag's arrow, from the source's centre to the target's (or by its offset).
    const arrowEnds = (arrow, entries) => {
      if (!arrow) return null;
      const centre = (id) => {
        const r = entries.find((e) => e.id === id)?.item?.rect;
        return r ? { x: r.left + r.width / 2, y: r.top + r.height / 2 } : null;
      };
      const from = centre(arrow.from);
      if (!from) return null;
      const to = typeof arrow.to === "string" ? centre(arrow.to) : { x: from.x + arrow.dx, y: from.y + arrow.dy };
      return to ? { from, to } : null;
    };

    const drawArrow = (layer, ends) => {
      const ns = "http://www.w3.org/2000/svg";
      const svg = doc.createElementNS(ns, "svg");
      svg.setAttribute("class", "arrow");
      const angle = Math.atan2(ends.to.y - ends.from.y, ends.to.x - ends.from.x);
      const head = (side) => `${ends.to.x + 14 * Math.cos(angle + side)},${ends.to.y + 14 * Math.sin(angle + side)}`;
      const path = doc.createElementNS(ns, "path");
      path.setAttribute("d", `M${ends.from.x},${ends.from.y}L${ends.to.x},${ends.to.y}`
        + `M${ends.to.x},${ends.to.y}L${head(Math.PI * 5 / 6)}M${ends.to.x},${ends.to.y}L${head(-Math.PI * 5 / 6)}`);
      svg.appendChild(path);
      layer.appendChild(svg);
    };

    const draw = ({ open, entries, current, candidateIds, arrow, pulse: pulseActive, bar: barConfig, bubble: bubbleConfig, banner: bannerText, accent }) => {
      if (!open && !bannerText) return;
      if (!overlay) {
        const host = doc.createElement("div");
        host.setAttribute("data-ds-gamepad", "");
        host.style.cssText = "position:fixed;inset:0;pointer-events:none;z-index:2147483647;";
        const root = host.attachShadow ? host.attachShadow({ mode: "closed" }) : host;
        const style = doc.createElement("style");
        // DS Control (UNIFY): the app's look — its accent, its focus ring, its key-hint bar, dynamic bubble and banner.
        style.textContent = `
          .dot{position:fixed;width:8px;height:8px;margin:-4px 0 0 -4px;border-radius:50%;
               background:var(--ds-accent,#4b6bfb);box-shadow:0 0 0 1.5px rgba(255,255,255,.92),0 1px 3px rgba(0,0,0,.45)}
          .ring{position:fixed;border:2px solid #fff;border-radius:10px;
                box-shadow:0 0 0 2px var(--ds-accent,#4b6bfb),0 0 0 4px rgba(10,12,20,.5),
                0 6px 18px color-mix(in srgb,var(--ds-accent,#4b6bfb) 35%,transparent)}
          .ring.is-pulsing{animation:ds-ask-ring-glow 1.5s linear infinite}
          .arrow{position:fixed;inset:0;width:100%;height:100%;overflow:visible}
          .arrow path{fill:none;stroke:var(--ds-accent,#4b6bfb);stroke-width:3;stroke-linecap:round;stroke-linejoin:round;
                stroke-dasharray:8 6;filter:drop-shadow(0 0 2px rgba(0,0,0,.45))}
          .candidate-ring{position:fixed;border:2px dashed color-mix(in srgb,var(--ds-accent,#4b6bfb) 88%,#fff);
                border-radius:10px;background:color-mix(in srgb,var(--ds-accent,#4b6bfb) 12%,transparent);
                box-shadow:0 0 0 1px rgba(10,12,20,.38)}
          .bar{position:fixed;left:50%;bottom:16px;transform:translateX(-50%);display:flex;align-items:center;gap:14px;
               height:40px;padding:0 16px;border:1px solid rgba(255,255,255,.14);border-radius:12px;
               background:rgba(22,24,32,.92);backdrop-filter:blur(10px);color:#c9ccd6;
               font:13px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;white-space:nowrap;
               box-shadow:0 8px 24px rgba(0,0,0,.35)}
          .title{color:#8b8fa0}
          .hint{display:inline-flex;align-items:center;gap:6px}
          .key{display:inline-grid;place-items:center;min-width:22px;height:22px;padding:0 6px;box-sizing:border-box;
               border:1px solid rgba(255,255,255,.26);border-radius:999px;background:#2a2d3a;color:#f3f4f8;
               font-size:11px;font-weight:600}
          .icon{width:22px;height:22px;fill:currentColor;color:#f3f4f8;flex:none}
          .label{color:#f3f4f8;max-width:320px;overflow:hidden;text-overflow:ellipsis;display:inline-block;
                 vertical-align:bottom}
          .bubble{position:fixed;display:flex;align-items:stretch;gap:10px;
                  max-width:min(560px,calc(100vw - 24px));max-height:calc(72vh);padding:12px 16px;
                  box-sizing:border-box;border:1px solid rgba(255,255,255,.20);border-radius:14px;
                  background:rgba(22,24,32,.96);backdrop-filter:blur(14px);color:#f5f6fa;
                  font:14px/1.5 -apple-system,BlinkMacSystemFont,system-ui,sans-serif;
                  box-shadow:0 8px 32px rgba(0,0,0,.46);overflow:hidden}
          .bubble.is-pulsing{border-color:color-mix(in srgb,var(--ds-accent,#4b6bfb) 55%,rgba(255,255,255,.35));
                             animation:ds-ask-bubble-glow 1.5s linear infinite}
          .bubble-stripe{width:3.5px;flex:none;border-radius:2px;background:var(--ds-accent,#4b6bfb)}
          .bubble.is-pulsing .bubble-stripe{animation:ds-ask-stripe-glow 1.5s linear infinite}
          @keyframes ds-ask-bubble-glow{
            0%,19%,41.5%,66.7%,100%{
              border-color:color-mix(in srgb,var(--ds-accent,#4b6bfb) 42%,rgba(255,255,255,.24));
              box-shadow:0 0 0 1px color-mix(in srgb,var(--ds-accent,#4b6bfb) 30%,transparent),
                         0 0 12px 1px color-mix(in srgb,var(--ds-accent,#4b6bfb) 24%,transparent),
                         inset 0 0 8px color-mix(in srgb,var(--ds-accent,#4b6bfb) 12%,transparent),
                         0 8px 32px rgba(0,0,0,.46);
            }
            1.4%,23.6%{
              border-color:color-mix(in srgb,var(--ds-accent,#4b6bfb) 72%,#fff);
              box-shadow:0 0 0 2px color-mix(in srgb,var(--ds-accent,#4b6bfb) 88%,#fff),
                         0 0 26px 5px color-mix(in srgb,var(--ds-accent,#4b6bfb) 74%,transparent),
                         0 0 46px 10px color-mix(in srgb,var(--ds-accent,#4b6bfb) 34%,transparent),
                         inset 0 0 18px color-mix(in srgb,var(--ds-accent,#4b6bfb) 42%,transparent),
                         0 8px 32px rgba(0,0,0,.46);
            }
            6.5%,28.7%{
              border-color:color-mix(in srgb,var(--ds-accent,#4b6bfb) 56%,rgba(255,255,255,.45));
              box-shadow:0 0 0 1.5px color-mix(in srgb,var(--ds-accent,#4b6bfb) 62%,transparent),
                         0 0 18px 3px color-mix(in srgb,var(--ds-accent,#4b6bfb) 46%,transparent),
                         inset 0 0 12px color-mix(in srgb,var(--ds-accent,#4b6bfb) 24%,transparent),
                         0 8px 32px rgba(0,0,0,.46);
            }
            45.8%{
              border-color:#fff;
              box-shadow:0 0 0 2.5px color-mix(in srgb,var(--ds-accent,#4b6bfb) 82%,#fff),
                         0 0 32px 7px color-mix(in srgb,var(--ds-accent,#4b6bfb) 86%,transparent),
                         0 0 56px 14px color-mix(in srgb,var(--ds-accent,#4b6bfb) 44%,transparent),
                         inset 0 0 22px color-mix(in srgb,var(--ds-accent,#4b6bfb) 52%,transparent),
                         0 8px 32px rgba(0,0,0,.46);
            }
            52%{
              border-color:color-mix(in srgb,var(--ds-accent,#4b6bfb) 64%,rgba(255,255,255,.55));
              box-shadow:0 0 0 1.5px color-mix(in srgb,var(--ds-accent,#4b6bfb) 68%,transparent),
                         0 0 20px 3px color-mix(in srgb,var(--ds-accent,#4b6bfb) 50%,transparent),
                         inset 0 0 14px color-mix(in srgb,var(--ds-accent,#4b6bfb) 28%,transparent),
                         0 8px 32px rgba(0,0,0,.46);
            }
          }
          @keyframes ds-ask-stripe-glow{
            0%,19%,41.5%,66.7%,100%{background:var(--ds-accent,#4b6bfb);box-shadow:0 0 6px color-mix(in srgb,var(--ds-accent,#4b6bfb) 38%,transparent)}
            1.4%,23.6%{background:color-mix(in srgb,var(--ds-accent,#4b6bfb) 55%,#fff);box-shadow:0 0 16px 3px color-mix(in srgb,var(--ds-accent,#4b6bfb) 90%,#fff)}
            45.8%{background:#fff;box-shadow:0 0 20px 4px color-mix(in srgb,var(--ds-accent,#4b6bfb) 85%,#fff)}
          }
          @keyframes ds-ask-ring-glow{
            0%,19%,41.5%,66.7%,100%{
              box-shadow:0 0 0 2px var(--ds-accent,#4b6bfb),0 0 0 4px rgba(10,12,20,.5),
                         0 6px 18px color-mix(in srgb,var(--ds-accent,#4b6bfb) 35%,transparent);
            }
            1.4%,23.6%{
              box-shadow:0 0 0 2.5px color-mix(in srgb,var(--ds-accent,#4b6bfb) 80%,#fff),0 0 0 4px rgba(10,12,20,.5),
                         0 0 28px 6px color-mix(in srgb,var(--ds-accent,#4b6bfb) 82%,transparent);
            }
            45.8%{
              box-shadow:0 0 0 3px #fff,0 0 0 5px rgba(10,12,20,.5),
                         0 0 36px 9px color-mix(in srgb,var(--ds-accent,#4b6bfb) 92%,transparent);
            }
          }
          @media (prefers-reduced-motion:reduce){
            .ring.is-pulsing,.bubble.is-pulsing,.bubble.is-pulsing .bubble-stripe{animation:none}
          }
          .bubble-content{display:flex;flex-direction:column;gap:5px;min-width:0;max-height:calc(72vh - 24px);overflow:hidden}
          .bubble-title{color:#a2a8c0;font-size:12px;font-weight:600;line-height:1.25;white-space:nowrap;
                        overflow:hidden;text-overflow:ellipsis;flex:none}
          .bubble-text{color:#f5f6fa;font-size:14px;line-height:1.5;white-space:pre-wrap;
                       overflow-wrap:anywhere;word-break:break-word;overflow-y:auto}
          .bubble-payload-label{margin-top:4px;color:#9ca2b8;font-size:11.5px;font-weight:600;line-height:1.25;flex:none}
          .bubble-payload{padding:8px 10px;border-radius:8px;border:1px solid rgba(255,255,255,.14);
                          background:rgba(10,12,18,.80);color:#f8f9fc;
                          font:13px/1.45 ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,monospace;
                          white-space:pre-wrap;overflow-wrap:anywhere;word-break:break-all;overflow-y:auto;max-height:46vh}
          .banner{position:fixed;left:50%;top:18px;transform:translateX(-50%);display:inline-flex;align-items:center;
                  gap:8px;height:32px;padding:0 14px;border:1px solid rgba(255,255,255,.16);border-radius:16px;
                  background:rgba(22,24,32,.92);backdrop-filter:blur(10px);color:#f3f4f8;
                  font:500 12.5px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;white-space:nowrap;
                  box-shadow:0 4px 20px rgba(0,0,0,.32)}
          .banner-dot{width:8px;height:8px;border-radius:50%;background:#ffb833;flex:none}`;
        const layer = doc.createElement("div");
        root.append(style, layer);
        (doc.documentElement || doc.body).appendChild(host);
        overlay = { host, layer };
      }
      // DS Control (UNIFY): the colour the app asked for (`appearance.web`); the default when it sent none.
      if (accent) overlay.host.style.setProperty("--ds-accent", accent); else overlay.host.style.removeProperty("--ds-accent");
      const layer = overlay.layer;
      layer.textContent = "";
      const vp = viewport();
      if (open) {
        entries.forEach((entry, index) => {
          const r = entry.item.rect;
          if (!core.visible(r, vp)) return;
          if (index === current || candidateIds.has(entry.id)) {
            const ring = doc.createElement("div");
            ring.className = index !== current ? "candidate-ring" : pulseActive ? "ring is-pulsing" : "ring";
            ring.style.left = `${r.left - 4}px`;
            ring.style.top = `${r.top - 4}px`;
            ring.style.width = `${r.width + 2}px`;
            ring.style.height = `${r.height + 2}px`;
            layer.appendChild(ring);
          } else {
            const dot = doc.createElement("div");
            dot.className = "dot";
            dot.style.left = `${r.left + Math.min(8, r.width / 2)}px`;
            dot.style.top = `${r.top + Math.min(8, r.height / 2)}px`;
            layer.appendChild(dot);
          }
        });
        const ends = arrowEnds(arrow, entries);
        if (ends) drawArrow(layer, ends);
        if (barConfig !== null) {
          const activeBar = barConfig ?? {
            title: "手柄选择",
            hints: [["cross", "打开"], ["square", "新标签"], ["triangle", "后退"], ["circle", "退出"]],
          };
          const bar = doc.createElement("div");
          bar.className = "bar";
          const title = doc.createElement("span");
          title.className = "title";
          title.textContent = activeBar.title ?? "";
          bar.appendChild(title);
          for (const [key, words] of activeBar.hints ?? []) {
            const hint = doc.createElement("span");
            hint.className = "hint";
            let cap;
            if (Object.hasOwn(DsPadIcons, key)) {
              cap = doc.createElementNS("http://www.w3.org/2000/svg", "svg");
              cap.setAttribute("class", "icon");
              cap.setAttribute("viewBox", "0 0 64 64");
              cap.setAttribute("role", "img");
              cap.setAttribute("aria-label", key);
              cap.setAttribute("data-key", key);
              const path = doc.createElementNS("http://www.w3.org/2000/svg", "path");
              path.setAttribute("d", DsPadIcons[key]);
              cap.appendChild(path);
            } else {
              cap = doc.createElement("span");
              cap.className = "key";
              cap.textContent = key;
            }
            hint.append(cap, words);
            bar.appendChild(hint);
          }
          const selected = activeBar.label ?? (current >= 0 ? entries[current].item.label : "");
          if (selected) {
            const label = doc.createElement("span");
            label.className = "label";
            label.textContent = selected;
            bar.appendChild(label);
          }
          layer.appendChild(bar);
        }
        if (bubbleConfig && (bubbleConfig.text || bubbleConfig.payload)) {
          const targetEntry = (bubbleConfig.targetId && entries.find((e) => e.id === bubbleConfig.targetId))
            || (current >= 0 ? entries[current] : null);
          const bubble = doc.createElement("div");
          bubble.className = pulseActive ? "bubble is-pulsing" : "bubble";
          const stripe = doc.createElement("div");
          stripe.className = "bubble-stripe";
          const content = doc.createElement("div");
          content.className = "bubble-content";
          if (bubbleConfig.title) {
            const bTitle = doc.createElement("div");
            bTitle.className = "bubble-title";
            bTitle.textContent = bubbleConfig.title;
            content.appendChild(bTitle);
          }
          if (bubbleConfig.text) {
            const bText = doc.createElement("div");
            bText.className = "bubble-text";
            bText.textContent = bubbleConfig.text;
            content.appendChild(bText);
          }
          if (bubbleConfig.payload) {
            if (bubbleConfig.payloadLabel) {
              const pLabel = doc.createElement("div");
              pLabel.className = "bubble-payload-label";
              pLabel.textContent = bubbleConfig.payloadLabel;
              content.appendChild(pLabel);
            }
            const pBox = doc.createElement("div");
            pBox.className = "bubble-payload";
            pBox.textContent = bubbleConfig.payload;
            content.appendChild(pBox);
          }
          bubble.append(stripe, content);
          bubble.style.left = "0px";
          bubble.style.top = "0px";
          layer.appendChild(bubble);
          const bw = bubble.offsetWidth || 280;
          const bh = bubble.offsetHeight || 76;
          const pos = placeBubble(bw, bh, targetEntry ? targetEntry.item.rect : null, vp.width || 1000, vp.height || 800);
          bubble.style.left = `${pos.left}px`;
          bubble.style.top = `${pos.top}px`;
        }
      }
      if (bannerText) {
        const banner = doc.createElement("div");
        banner.className = "banner";
        const dot = doc.createElement("span");
        dot.className = "banner-dot";
        const text = doc.createElement("span");
        text.textContent = bannerText;
        banner.append(dot, text);
        layer.appendChild(banner);
      }
    };

    const remove = () => {
      if (overlay) overlay.host.remove();
      overlay = null;
    };

    return { draw, remove };
  },
};

globalThis.DsPickOverlay = DsPickOverlay;
globalThis.DsPadIcons = DsPadIcons;

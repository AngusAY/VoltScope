(() => {
  const REPO = "AngusAY/VoltScope";
  const RELEASE_API = `https://api.github.com/repos/${REPO}/releases/latest`;
  const FALLBACK_URL = `https://github.com/${REPO}/releases/latest`;

  const downloadBtn = document.getElementById("download-btn");
  const downloadLabel = document.getElementById("download-label");
  const releaseVersionEl = document.getElementById("release-version");
  const releaseAssetEl = document.getElementById("release-asset");

  function formatBytes(bytes) {
    if (!bytes || bytes <= 0) return "";
    const mb = bytes / (1024 * 1024);
    return `${mb.toFixed(1)} MB`;
  }

  function pickBestAsset(assets) {
    if (!Array.isArray(assets) || assets.length === 0) return null;
    const dmgs = assets.filter((a) => a.name && a.name.toLowerCase().endsWith(".dmg"));
    const uniDmg = dmgs.find((a) => a.name.toLowerCase().includes("universal"));
    if (uniDmg) return uniDmg;
    if (dmgs[0]) return dmgs[0];
    const zips = assets.filter((a) => a.name && a.name.toLowerCase().endsWith(".zip"));
    const uniZip = zips.find((a) => a.name.toLowerCase().includes("universal"));
    return uniZip || zips[0] || null;
  }

  function safeGitHubRepoUrl(rawUrl) {
    if (typeof rawUrl !== "string" || !rawUrl.trim()) return null;
    try {
      const parsed = new URL(rawUrl.trim());
      if (parsed.protocol !== "https:") return null;
      if (parsed.hostname !== "github.com") return null;
      if (!parsed.pathname.startsWith(`/${REPO}/`)) return null;
      return parsed.toString();
    } catch {
      return null;
    }
  }

  async function hydrateLatestRelease() {
    if (!downloadBtn) return;
    try {
      const res = await fetch(RELEASE_API, {
        headers: { Accept: "application/vnd.github+json" },
        signal: AbortSignal.timeout(8000)
      });
      if (!res.ok) return;
      const data = await res.json();
      const tag = data.tag_name || "v1.0.0";
      const asset = pickBestAsset(data.assets);

      if (releaseVersionEl) {
        releaseVersionEl.textContent = tag;
      }

      const safeAssetUrl = asset ? safeGitHubRepoUrl(asset.browser_download_url) : null;
      const safeReleaseUrl = safeGitHubRepoUrl(data.html_url);

      if (asset && safeAssetUrl) {
        downloadBtn.href = safeAssetUrl;
        if (downloadLabel) {
          downloadLabel.textContent = `Download VoltScope ${tag}`;
        }
        if (releaseAssetEl) {
          const sizeStr = formatBytes(asset.size);
          releaseAssetEl.textContent = sizeStr ? `Universal · ${sizeStr}` : "Universal DMG";
        }
      } else {
        downloadBtn.href = safeReleaseUrl || FALLBACK_URL;
      }
    } catch {
      // Keep graceful static fallback link to GitHub Releases.
    }
  }

  // Interactive sample instrument tabs
  const tabs = document.querySelectorAll("[data-tab]");
  const panels = document.querySelectorAll(".tab-panel");

  tabs.forEach((tab) => {
    tab.addEventListener("click", () => {
      const target = tab.getAttribute("data-tab");
      tabs.forEach((t) => {
        const active = t === tab;
        t.classList.toggle("is-active", active);
        t.setAttribute("aria-selected", String(active));
      });
      panels.forEach((panel) => {
        const active = panel.id === `panel-${target}`;
        panel.classList.toggle("is-active", active);
        panel.hidden = !active;
      });
    });
  });

  // Copy buttons
  document.querySelectorAll("[data-copy]").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const targetId = btn.getAttribute("data-copy");
      const codeEl = document.getElementById(targetId);
      if (!codeEl) return;
      const prev = btn.textContent;
      try {
        await navigator.clipboard.writeText(codeEl.textContent.trim());
        btn.textContent = "Copied";
      } catch {
        btn.textContent = "Failed";
      } finally {
        setTimeout(() => {
          btn.textContent = prev;
        }, 1600);
      }
    });
  });

  hydrateLatestRelease();
})();

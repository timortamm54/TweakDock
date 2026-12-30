(() => {
  const button = document.getElementById("download-zip");
  const version = document.getElementById("download-version");
  if (!button || !version) return;
  let checking = true;
  let queued = false;
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 1900);
  const latest = fetch("https://api.github.com/repos/timortamm54/TweakDock/releases/latest", {
    signal: controller.signal, credentials: "omit", referrerPolicy: "no-referrer"
  }).then(response => response.ok ? response.json() : null).then(release => {
    const tag = release?.tag_name;
    if (release?.prerelease || release?.draft ||
        typeof tag !== "string" || !/^v?[0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?$/.test(tag)) return;
    const filename = "TweakDock-" + tag.replace(/^v/, "") + ".zip";
    const expected = "https://github.com/timortamm54/TweakDock/releases/download/" + tag + "/" + filename;
    const assets = Array.isArray(release.assets) ? release.assets : [];
    if (!assets.some(asset => asset?.name === filename && asset.browser_download_url === expected)) return;
    button.href = expected;
    version.textContent = tag.startsWith("v") ? tag : "v" + tag;
  }).catch(() => {}).finally(() => {
    clearTimeout(timeout);
    checking = false;
  });
  button.addEventListener("click", event => {
    if (!checking || event.button > 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    if (queued) return;
    queued = true;
    latest.then(() => location.assign(button.href)).finally(() => { queued = false; });
  });
})();

#!/usr/bin/env node
/**
 * Generate Sparkle 2 appcast.xml from release metadata & CHANGELOG.md.
 * Zero dependencies. Used by Release Guard CI to publish appcast.xml alongside the notarized ZIP.
 */
import fs from "node:fs";
import path from "node:path";

function parseArgs(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i += 1) {
    const key = argv[i];
    if (key.startsWith("--")) {
      out[key.slice(2)] = argv[i + 1];
      i += 1;
    }
  }
  return out;
}

function escapeXml(str) {
  return String(str)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

function formatBullet(raw) {
  let text = escapeXml(raw);
  text = text.replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>");
  text = text.replace(/`([^`]+)`/g, "<code>$1</code>");
  return text;
}

function extractBulletsFromMarkdown(filePath, filterVersion) {
  if (!filePath || !fs.existsSync(filePath)) return [];
  const lines = fs.readFileSync(filePath, "utf8").split(/\r?\n/);
  let capturing = !filterVersion;
  const bullets = [];
  for (const line of lines) {
    if (filterVersion) {
      const heading = line.match(/^## \[([^\]]+)\]/);
      if (heading) {
        if (capturing) break;
        const ver = heading[1].replace(/^v/, "");
        if (ver === filterVersion.replace(/^v/, "")) capturing = true;
        continue;
      }
    }
    if (!capturing) continue;
    const bullet = line.match(/^\s*-\s+(.*)$/);
    if (bullet) bullets.push(`<li>${formatBullet(bullet[1])}</li>`);
  }
  return bullets;
}

function extractReleaseNotesHtml(changelogPath, releaseNotesPath, appName, version) {
  const safeNotes = `<p>${escapeXml(appName)} ${escapeXml(version)}</p>`;
  let bullets = extractBulletsFromMarkdown(changelogPath, version);
  if (!bullets.length && releaseNotesPath) {
    bullets = extractBulletsFromMarkdown(releaseNotesPath, null);
  }
  const upgradeNotice =
    "<p><strong>System Extension upgrade note:</strong> Guard stays blocking while updating. After relaunch, click <em>Resume checks…</em> and approve any macOS Network System Extension prompt before reopening Claude.</p>";
  if (!bullets.length) return `${safeNotes}${upgradeNotice}`;
  return `<ul>${bullets.join("")}</ul>${upgradeNotice}`;
}

const args = parseArgs(process.argv.slice(2));
const appName = args["app-name"] || "fuck-anthropic guard";
const owner = args.owner || "LeiZiKang";
const repo = args.repo || "fuck-anthropic-guard";
const minOs = args["min-os"] || "14.0";
const version = (args.version || "").replace(/^v/, "");
const build = args.build || "";
const zipUrl = args["zip-url"] || "";
const length = args.length || "";
const edSignature = args["ed-signature"] || "";
const pubDate = args["pub-date"] || new Date().toUTCString();
const outPath = path.resolve(args.out || "dist/ci-release/appcast.xml");
const changelogPath = path.resolve(args.changelog || "CHANGELOG.md");
const releaseNotesPath = args["release-notes"] ? path.resolve(args["release-notes"]) : "";

if (!version || !build || !zipUrl || !length || !edSignature) {
  console.error(
    "Usage: generate-appcast.mjs --version X.Y.Z --build N --zip-url URL --length BYTES --ed-signature SIG [--min-os 14.0] [--out appcast.xml]"
  );
  process.exit(1);
}
if (!zipUrl.startsWith("https://")) {
  console.error("Invalid --zip-url: must start with https://");
  process.exit(1);
}
if (!/^\d+$/.test(length) || Number(length) <= 0) {
  console.error("Invalid --length: must be a positive integer byte count");
  process.exit(1);
}

const notesHtml = extractReleaseNotesHtml(changelogPath, releaseNotesPath, appName, version).replaceAll("]]>", "]]]]><![CDATA[>");
const pagesBase = `https://${owner.toLowerCase()}.github.io/${repo}/`;
const releaseLink = `https://github.com/${owner}/${repo}/releases/tag/v${version}`;

const xml = `<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>${escapeXml(appName)} Releases</title>
    <link>${escapeXml(pagesBase)}</link>
    <description>Signed Sparkle 2 updates for ${escapeXml(appName)} (macOS ${escapeXml(minOs)}+). Manual confirmation required before installing System Extension updates.</description>
    <language>en</language>
    <item>
      <title>Version ${escapeXml(version)}</title>
      <pubDate>${escapeXml(pubDate)}</pubDate>
      <sparkle:version>${escapeXml(build)}</sparkle:version>
      <sparkle:shortVersionString>${escapeXml(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>${escapeXml(minOs)}</sparkle:minimumSystemVersion>
      <link>${escapeXml(releaseLink)}</link>
      <description><![CDATA[${notesHtml}]]></description>
      <enclosure
        url="${escapeXml(zipUrl)}"
        sparkle:edSignature="${escapeXml(edSignature)}"
        length="${escapeXml(length)}"
        type="application/octet-stream"
      />
    </item>
  </channel>
</rss>
`;

fs.mkdirSync(path.dirname(outPath), { recursive: true });
fs.writeFileSync(outPath, xml, "utf8");
console.log(`Generated ${outPath} for ${appName} v${version} (build ${build}).`);

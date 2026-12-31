// Escape markdown-special characters in link text to prevent injection
function escapeMarkdownLinkText(text) {
  return text
    .replace(/\\/g, '\\\\')
    .replace(/\[/g, '\\[')
    .replace(/\]/g, '\\]')
    .replace(/\n/g, ' ')
    .replace(/\r/g, '');
}

// Matches markdown links too, so that URLs inside them can be skipped
// Note: Uses negative lookbehind (?<!...) which requires ES2018+
// Supported in Chrome 62+, Firefox 78+, Safari 16.4+, Node 18+
var LINK_OR_URL = /(?<!\\)\[(?:\\.|[^\[\]\\\n])*\]\((?:[^()\n]|\([^()\n]*\))*\)|(?<!\]\()https?:\/\/[^\s)\]<>"]+/g;

// Calls replace with each URL not already in markdown link format
function replaceBareUrls(content, replace) {
  return content.replace(LINK_OR_URL, function(match) {
    if (match[0] === '[') return match;

    // Strip trailing punctuation that's unlikely to be part of the URL
    var url = match.replace(/[.,;:!?]+$/, '');
    return replace(url) + match.slice(url.length);
  });
}

function extractBareUrls(content) {
  var urls = new Set();
  replaceBareUrls(content, function(url) {
    urls.add(url);
    return url;
  });
  return Array.from(urls);
}

function linkBareUrl(content, url, title) {
  var link = '[' + escapeMarkdownLinkText(title) + '](' + url + ')';
  return replaceBareUrls(content, function(bareUrl) {
    return bareUrl === url ? link : bareUrl;
  });
}

if (typeof module !== 'undefined' && module.exports) {
  module.exports = { extractBareUrls: extractBareUrls, escapeMarkdownLinkText: escapeMarkdownLinkText, linkBareUrl: linkBareUrl };
}

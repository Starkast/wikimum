const { test } = require('node:test');
const assert = require('node:assert');
const { extractBareUrls, escapeMarkdownLinkText, linkBareUrl } = require('../../public/javascripts/link_titles.js');

test('extracts simple URL', () => {
  const content = 'Check out https://example.com for more info';
  const urls = extractBareUrls(content);
  assert.deepStrictEqual(urls, ['https://example.com']);
});

test('extracts multiple URLs', () => {
  const content = 'See https://example.com and http://test.org';
  const urls = extractBareUrls(content);
  assert.deepStrictEqual(urls, ['https://example.com', 'http://test.org']);
});

test('ignores URLs in markdown links', () => {
  const content = 'Check [Example](https://example.com) for info';
  const urls = extractBareUrls(content);
  assert.deepStrictEqual(urls, []);
});

test('extracts bare URL but ignores same URL in markdown link', () => {
  const content = 'Visit https://bare.com and [Linked](https://linked.com)';
  const urls = extractBareUrls(content);
  assert.deepStrictEqual(urls, ['https://bare.com']);
});

test('deduplicates URLs', () => {
  const content = 'https://example.com and again https://example.com';
  const urls = extractBareUrls(content);
  assert.deepStrictEqual(urls, ['https://example.com']);
});

test('extracts URL with path and query', () => {
  const content = 'See https://example.com/path/to/page?query=1';
  const urls = extractBareUrls(content);
  assert.deepStrictEqual(urls, ['https://example.com/path/to/page?query=1']);
});

test('handles URL appearing both bare and in markdown link', () => {
  const content = 'https://example.com and [Example](https://example.com)';
  const urls = extractBareUrls(content);
  assert.deepStrictEqual(urls, ['https://example.com']);
});

test('returns empty array for content with no URLs', () => {
  const content = 'Just some text without any links';
  const urls = extractBareUrls(content);
  assert.deepStrictEqual(urls, []);
});

test('handles URLs at end of sentence', () => {
  const content = 'Check this: https://example.com.';
  const urls = extractBareUrls(content);
  assert.deepStrictEqual(urls, ['https://example.com']);
});

test('handles URLs in parentheses', () => {
  const content = 'Info (see https://example.com) here';
  const urls = extractBareUrls(content);
  assert.deepStrictEqual(urls, ['https://example.com']);
});

test('extracts URL with fragment', () => {
  const content = 'See https://example.com/page#section for details';
  const urls = extractBareUrls(content);
  assert.deepStrictEqual(urls, ['https://example.com/page#section']);
});

test('escapes brackets in title', () => {
  const title = 'Page [with] brackets';
  assert.strictEqual(escapeMarkdownLinkText(title), 'Page \\[with\\] brackets');
});

test('escapes backslashes in title', () => {
  const title = 'Path\\to\\file';
  assert.strictEqual(escapeMarkdownLinkText(title), 'Path\\\\to\\\\file');
});

test('replaces newlines with spaces', () => {
  const title = 'Line1\nLine2\r\nLine3';
  assert.strictEqual(escapeMarkdownLinkText(title), 'Line1 Line2 Line3');
});

test('handles title with mixed special chars', () => {
  const title = 'Test [1] with\\slash\nand newline';
  assert.strictEqual(escapeMarkdownLinkText(title), 'Test \\[1\\] with\\\\slash and newline');
});

test('ignores URLs in the text of markdown links', () => {
  const content = '[https://example.com](https://example.com) and [![Alt](https://example.com/a.png)](https://example.org)';
  assert.deepStrictEqual(extractBareUrls(content), []);
});

test('ignores the URL of a link with brackets in its text', () => {
  assert.deepStrictEqual(extractBareUrls('[a [b] c](https://example.com)'), []);
});

test('ignores links to URLs with parentheses', () => {
  assert.deepStrictEqual(extractBareUrls('[https://example.com/a_(b)](https://example.com/a_(b))'), []);
});

test('links every bare occurrence of a URL', () => {
  const content = 'https://example.com, [Old](https://example.com) (https://example.com)';
  assert.strictEqual(
    linkBareUrl(content, 'https://example.com', 'New'),
    '[New](https://example.com), [Old](https://example.com) ([New](https://example.com))'
  );
});

test('leaves URLs that only start the same alone', () => {
  const content = 'https://example.com\nhttps://example.com/page\nhttps://example.com.au';
  assert.strictEqual(
    linkBareUrl(content, 'https://example.com', 'Home'),
    '[Home](https://example.com)\nhttps://example.com/page\nhttps://example.com.au'
  );
});

test('keeps dollar signs in titles', () => {
  assert.strictEqual(linkBareUrl('https://example.com', 'https://example.com', "$& $1 $' $$"), "[$& $1 $' $$](https://example.com)");
});

test('leaves URLs in titles alone', () => {
  const content = linkBareUrl('https://a.example https://b.example', 'https://a.example', 'About https://b.example [b]');
  assert.strictEqual(
    linkBareUrl(content, 'https://b.example', 'B'),
    '[About https://b.example \\[b\\]](https://a.example) [B](https://b.example)'
  );
});

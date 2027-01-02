# Changelog

## 0.9.0

### Security

- Rendered html goes through an allowlist of elements, attributes and url protocols. Before this, page
  content could run scripts in many ways, uppercase tags like `<SCRIPT>` being the simplest.
- Attributes, image titles, link protocols, table of contents entries and error messages are escaped or
  checked where they are rendered as well.
- A `<template>` tag in a page can no longer pose as a real template and reach the `cache` handler.
- Procs given to `Parser.new` only affect that parser. They used to be defined on the class, so every
  parser created later used them too.
- `{{#capture:}}` no longer changes the `:params` hash of the application.
- Limits on nesting, expanded size and padding, and templates that include each other are detected.
- Page content no longer makes `to_html` raise (invalid UTF-8, division by zero, `<source>` without a
  language, headings like `===A===`, `==B==`, `=C=`, ...).

### Upgrading

- Html returned by your own handlers is sanitized as well. Use `:allowed_elements`, `:allowed_attributes` and
  `:allowed_protocols` to allow more, or `:sanitize => false` to turn it off.
- Urls with an unknown protocol become relative: a handler returning `Help:Links` results in
  `href="./Help:Links"`.
- Ruby 3.3 or later is required.
- `i18n` and `loofah` are dependencies now. `twitter-text`, `htmlentities`, `rexml` and `json` no longer are,
  and neither is libidn. `rinku` is not used anymore if it happens to be installed, so only http and https
  urls are linked automatically.
- `<math>` without blahtex results in `<span class="math">\(...\)</span>` for MathJax or KaTeX. The Google
  service used before no longer exists. `:math_formatter` has no effect.
- `<source>` highlighted with pygments uses inline styles instead of a style element.
- Template fragments are identified by a SHA256 digest instead of MD5. The `cache` handler gets it as `:sha256`,
  `:md5` is gone, and fragments stored under the old digests are not found anymore.
- Section ids keep non-ascii characters: `Über uns` has the id `Über_uns` instead of `ber_uns`, and `What’s new` has
  `What’s_new`. Links to the old ids do not work anymore, and `section_link` gets the new ones unescaped.
- Section ids leave out the markup of bold, italic and links: `'''Setup'''` has the id `Setup` instead of `bSetupb`,
  and `[[Page|read more]]` has `read_more`.
- `Math.eval` is gone.
- The Lua extension (`<lua>` and `{{#luaexpr:}}`) is gone, along with its options and `String#addslashes`. The
  `rubyluabridge` gem it needed is not available anymore.

### Fixed

- Html in unclosed or uppercase `<pre>` tags and `<source>` is shown instead of rendered, and entities are not
  escaped twice.
- Links between a reference and the list work if its name has uppercase letters or spaces.
- Automatic links with an `&` in the url.
- Html and links in template arguments.
- Template parameters with a space in the name: the value of `{{{first name}}}` ended up in `{{{name}}}`.
- A link that is not closed at the end of the page is shown as text.
- `{{#ifexpr:}}` uses the second branch if the expression is false or 0, it always used the first.
- `<source>` with an unknown language, or without one, shows the code as plain text instead of an error.
- Code before the first blank line in `<source>` is no longer lost.
- The table of contents works for headings like `日本語`, and for headings with a comment.
- The table of contents and the edit links work for headings with bold text, italic text or links.
- `width` on images and table cells.

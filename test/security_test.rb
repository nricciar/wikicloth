# encoding: utf-8
require File.expand_path(File.join(File.dirname(__FILE__),'test_helper'))
require 'nokogiri'
require 'tempfile'
require 'timeout'

class SecurityTest < Test::Unit::TestCase

  class TemplateParser < WikiCloth::Parser
    template do |name|
      case name
      when "echo" then "{{{1}}}"
      when "attr" then "<div title=\"{{{1}}}\">x</div>"
      when "a" then "{{b}}"
      when "b" then "{{a}}"
      when "leak" then "[{{{__token}}}] {{debug:param|__token}}"
      when "big" then "x" * 1000
      end
    end
  end

  # handler written the way people do, without any escaping
  class NaiveParser < WikiCloth::Parser
    url_for { |page| page }
    image_url_for { |image| image }
    external_link { |url,text| "<a href=\"#{url}\">#{text.blank? ? url : text}</a>" }
    link_for { |page,text| "<a href=\"#{page}\">#{text}</a>" }
  end

  PAYLOADS = {
    "a javascript" => '<a href="javascript:alert(1)">x</a>',
    "a javascript slashes" => '<a href="javascript://%0aalert(1)">x</a>',
    "a leading space" => '<a href=" javascript:alert(1)">x</a>',
    "a mixed case" => '<a href="JaVaScRiPt:alert(1)">x</a>',
    "a tab in protocol" => "<a href=\"java\tscript:alert(1)\">x</a>",
    "a entity in protocol" => '<a href="java&#115;cript:alert(1)">x</a>',
    "a named entity in protocol" => '<a href="javascript&colon;alert(1)">x</a>',
    "a entity without semicolon" => '<a href="&#106avascript:alert(1)">x</a>',
    "a vbscript" => '<a href="vbscript:msgbox(1)">x</a>',
    "a other host" => '<a href="//example.com">x</a>',
    "external javascript" => '[javascript://%0aalert(1) x]',
    "external data" => '[data://text/html,x y]',
    "external attribute" => '[http://a.com/"onmouseover="alert(1) x]',
    "external text" => '[http://a.com <script>alert(1)</script>]',
    "external text uppercase" => '[http://a.com <SCRIPT>alert(1)</SCRIPT>]',
    "internal javascript" => '[[javascript:alert(1)]]',
    "internal javascript text" => '[[javascript:alert(1)|x]]',
    "internal colon javascript" => '[[:javascript:alert(1)|x]]',
    "internal attribute" => '[[a" onclick="alert(1)|x]]',
    "img onerror" => '<img src="x" onerror="alert(1)">x</img>',
    "img src javascript" => '<img src="javascript:alert(1)"/>',
    "style" => '<div style="background:url(javascript:alert(1))">x</div>',
    "table attribute" => "{| onmouseover=\"alert(1)\"\n|x\n|}",
    "table break out" => "{| ><img src=x onerror=alert(1)\n|x\n|}",
    "table row" => "{|\n|- onclick=\"alert(1)\"\n|x\n|}",
    "table caption" => "{|\n|+ onclick=\"alert(1)\"|cap\n|-\n|x\n|}",
    "table cell" => "{|\n|title='\" onmouseover=\"alert(1)'|x\n|}",
    "image title" => '[[Image:a.jpg|" onerror="alert(1)]]',
    "image name" => '[[Image:x" onerror="alert(1).jpg|t]]',
    "thumb title" => '[[Image:x.jpg|thumb|" onmouseover="alert(1)]]',
    "thumb name" => '[[Image:x" onmouseover="alert(1)|thumb|c]]',
    "uppercase script" => '<SCRIPT>alert(1)</SCRIPT>',
    "uppercase img" => '<IMG SRC=x ONERROR=alert(1)>',
    "script" => '<script>alert(1)</script>',
    "iframe" => '<iframe src="javascript:alert(1)"></iframe>',
    "svg slash" => '<svg/onload=alert(1)>',
    "img slash" => '<img/src=x/onerror=alert(1)>',
    "img tab" => "<img\tsrc=x\tonerror=alert(1)>",
    "img newline" => "<img\nsrc=x\nonerror=alert(1)>",
    "comment in tag" => '<scr<!-- x -->ipt>alert(1)</script>',
    "comment before tag" => '<<!-- x -->img src=x onerror=alert(1)>',
    "nested in b" => '<b><SCRIPT>alert(1)</SCRIPT></b>',
    "in heading" => '== <IMG SRC=x ONERROR=alert(1)> ==',
    "in list" => "* <IMG SRC=x ONERROR=alert(1)>\n",
    "tag script" => '{{#tag:script|alert(1)}}',
    "tag attribute" => '{{#tag:img|onerror="alert(1)"|src="x"|y}}',
    "tag name" => '{{#tag:img src=x onerror=alert(1)}}',
    "tag href" => '{{#tag:a|href="javascript:alert(1)"|x}}',
    "debug buffer" => '<b>{{debug:buffer}}</b>',
    "ref name" => %q{<ref name='"><img src=x onerror=alert(1)>'>a</ref>},
    "ref group" => %q{<ref group='<img src=x onerror=alert(1)>'>a</ref>},
    "references" => '<ref name="a"><IMG SRC=x ONERROR=alert(1)></ref><references/>',
    "heading script" => '== <script>alert(1)</script> ==',
    "heading tooltip" => '== " onmouseover="alert(1) ==',
    "toc" => "__TOC__\n== <img src=x onerror=alert(1)> ==\n",
    "toc script" => "__TOC__\n=<script>alert(1)</script>=\n",
    "expression error" => '{{#expr:<IMG src=x onerror=alert(1)>}}',
    "pad" => '{{#pad:script>alert(1)</script>|40|<}}',
    "sub" => '{{#sub:x<IMG src=x onerror=alert(1)>|1|40}}',
    "sub half a tag" => '{{#sub:<b>x</b>|0|2}} onmouseover=alert(1)>x',
    "capture" => '{{#capture:a|<IMG src=x onerror=alert(1)>}}{{a}}',
    "glued by if" => '<{{#if:1|img src=x onerror=alert(1)}}>',
    "glued by behavior switch" => '<__NOEDITSECTION__img src=x onerror=alert(1)>',
    "poem" => '<poem><IMG src=x onerror=alert(1)></poem>',
    "nowiki" => '<nowiki><IMG src=x onerror=alert(1)></nowiki>',
    "nowiki lowercase" => '<nowiki><img src=x onerror=alert(1)></nowiki>',
    "source lang" => '<source lang="<img src=x onerror=alert(1)>">x</source>',
    "source" => '<source lang="ruby"><img src=x onerror=alert(1)></source>',
    "math" => '<math>"onerror="alert(1)</math>',
    "math html" => '<math><img src=x onerror=alert(1)></math>',
    "escaped" => '&lt;img src=x onerror=alert(1)&gt;',
    "pre escaped" => '<pre>&lt;img src=x onerror=alert(1)&gt; http://a.com</pre>',
    "pre" => '<pre><img src=x onerror=alert(1)></pre>',
    "code uppercase" => '<CODE><img src=x onerror=alert(1)></CODE>',
    "template argument" => '{{echo|<IMG src=x onerror=alert(1)>}}',
    "template argument escaped" => '{{echo|&lt;img src=x onerror=alert(1)&gt;}}',
    "template in attribute" => '{{attr|" onmouseover="alert(1)}}',
    "template tag" => '<template __name="x"><IMG src=x onerror=alert(1)></template>',
    "glued to an empty variable" => '<{{x}}img src=x onerror=alert(1)>',
    "glued to a parameter" => '{{{a|<}}}img src=x onerror=alert(1)>',
    "glued to an unclosed tag" => '<<nowiki>img src=x onerror=alert(1)>',
    "behavior switch in protocol" => '<a href="__NOTOC__javascript:alert(1)">x</a>',
    "behavior switch in external link" => '[__NOTOC__javascript://%0aalert(1) x]',
    "url in text" => 'http://a.com/"onmouseover="alert(1)',
  }

  FORBIDDEN = %w(script iframe svg style object embed form link meta base)

  # What a browser could run in this html. The tree comes from an html5
  # parser because that is what a browser uses.
  def executable(html)
    Nokogiri::HTML5.fragment(html).css("*").flat_map { |node|
      ret = FORBIDDEN.include?(node.name) ? [node.name] : []
      node.attributes.each do |name,attr|
        ret << "#{node.name} #{name}" if name =~ /\Aon/i
        ret << "#{node.name} #{name}=#{attr.value}" if attr.value.gsub(/[\x00-\x20]/,'') =~ /\A(javascript|vbscript|data):/i
        ret << "#{node.name} #{name}=#{attr.value}" if name == "style" && attr.value =~ /url|expression/i
      end
      ret
    }
  end

  def render(data, options={}, klass=TemplateParser)
    klass.new({ :data => data }.merge(options)).to_html
  end

  def assert_finishes(seconds=5)
    Timeout.timeout(seconds) { yield }
  rescue Timeout::Error
    flunk "took more than #{seconds} seconds"
  end

  data(PAYLOADS)
  test "nothing executable is rendered" do |payload|
    [payload, "#{payload}\n", "x\n\n#{payload}\n\ny\n"].each do |data|
      assert_equal [], executable(render(data)), data
      assert_equal [], executable(render(data, {}, NaiveParser)), data
      assert_equal [], executable(render(data, :fast => false)), data
    end
  end

  # the sanitizer is a safety net, output should be fine without it
  data(PAYLOADS)
  test "nothing executable is rendered without the sanitizer" do |payload|
    ["#{payload}\n", "x\n\n#{payload}\n\ny\n"].each do |data|
      assert_equal [], executable(render(data, :sanitize => false)), data
    end
  end

  test "sanitizer" do
    clean = lambda { |html,options={}| WikiCloth::Sanitizer.sanitize(html, options) }
    assert_equal '<b class="x">a</b> &amp; b', clean.call('<b class="x" onclick="y">a</b> &amp; b')
    assert_equal '&lt;video src="a">', clean.call('<video src="a">')
    assert_equal '<video src="a">', clean.call('<video src="a">', :allowed_elements => [:video])
    assert_equal '<b data-x="1">', clean.call('<b data-x="1">', :allowed_attributes => ["data-x"])
    assert_equal '<a href="./foo:bar">', clean.call('<a href="foo:bar">')
    assert_equal '<a href="foo:bar">', clean.call('<a href="foo:bar">', :allowed_protocols => ["foo"])
    assert_equal '<a href="/a?b=1&amp;c=2">', clean.call("<a href='/a?b=1&c=2'>")
    assert_equal 'a &lt; b &lt;', clean.call('a < b <')
    assert_equal '&lt;b title="x', clean.call('<b title="x')
    assert_equal '&lt;!-- a <b> -->', clean.call('<!-- a <b> -->')
    assert_equal '<img src="data:image/png;base64,AAAA">', clean.call('<img src="data:image/png;base64,AAAA">')
    assert_equal '<div style="column-count:4;">', clean.call('<div style="column-count:4;position:fixed">')
  end

  test "sanitizer can be turned off" do
    parser = Class.new(WikiCloth::Parser) { link_for { |page,text| "<video src=\"#{page}\"></video>" } }
    assert_match(/&lt;video/, render("[[a]]\n", {}, parser))
    assert_match(/<video/, render("[[a]]\n", { :sanitize => false }, parser))
    assert_match(/<video/, render("[[a]]\n", { :allowed_elements => ["video"] }, parser))
  end

  test "options survive replacing a section" do
    parser = Class.new(WikiCloth::Parser) { link_for { |page,text| "<video src=\"#{page}\"></video>" } }
    wiki = parser.new(:data => "= A =\nx\n", :allowed_elements => ["video"])
    wiki.put_section("A", "= A =\n[[a]]\n")
    assert_match(/<video/, wiki.to_html)
  end

  test "unclosed links are text" do
    assert_equal "\n<p>a [[b|c</p>", render("a [[b|c\n")
    assert_equal "\n<p>a [http://a.com b</p>".sub("http://a.com", '<a href="http://a.com">http://a.com</a>'), render("a [http://a.com b")
    assert_match(/<a href="b">bs<\/a>/, render("[[b]]s"))
  end

  test "namespaced page names stay links" do
    assert_match(/<a href="\.\/foo:Bar">Foo:Bar<\/a>/, render("[[Foo:Bar]]"))
  end

  test "escaped tags show entities as written" do
    assert_match(/<pre>&lt;b&gt; a-b &amp; c<\/pre>/, render("<pre>&lt;b> a-b & c</pre>\n"))
    assert_match(/a-b &lt; \[\[c\]\]/, render("<nowiki>a-b &lt; [[c]]</nowiki>\n"))
  end

  test "autolink" do
    { "http://a.com/?b=1&c=2" => '<a href="http://a.com/?b=1&amp;c=2">http://a.com/?b=1&amp;c=2</a>',
      "(http://a.com/)." => '(<a href="http://a.com/">http://a.com/</a>).',
      "http://a.com/b_(c), d" => '<a href="http://a.com/b_(c)">http://a.com/b_(c)</a>, d',
      "http:// x" => 'http:// x' }.each do |text,html|
      assert_equal html, text.auto_link
    end
  end

  test "template arguments keep their markup" do
    assert_match(/<a href="Foo">Foo<\/a>/, render("{{echo|[[Foo]]}}\n"))
    assert_match(/<b>x<\/b> &amp; "y"/, render("{{echo|<b>x</b> &amp; \"y\"}}\n"))
  end

  test "procs given as options only affect that parser" do
    a = WikiCloth::Parser.new(:data => "[[p]]", :url_for => proc { |args| "/a/#{args.first}" })
    b = WikiCloth::Parser.new(:data => "[[p]]")
    assert_match(/href="\/a\/p"/, a.to_html)
    assert_match(/href="p"/, b.to_html)
  end

  test "documents can not change the params of the application" do
    params = { "PAGENAME" => "Home" }
    assert_match(/hijacked/, render("{{#capture:PAGENAME|hijacked}}{{PAGENAME}}", :params => params))
    assert_equal({ "PAGENAME" => "Home" }, params)
  end

  test "translations are not changed by rendering" do
    assert_match(/Edit section: One/, render("== One ==\n"))
    assert_match(/Edit section: Two/, render("== Two ==\n"))
  end

  test "unknown locale falls back to the default" do
    assert_match(/Edit section: One/, render("== One ==\n", :locale => :xx))
  end

  test "pages can not pose as a template" do
    cached = []
    parser = Class.new(TemplateParser) { cache { |item| cached << item[:name] } }
    render("<template __name=\"Main_Page\" __hash=\"x\">evil</template>\n", {}, parser)
    render("<template __token=\"\" __name=\"Main_Page\" __hash=\"x\">evil</template>\n", {}, parser)
    assert_equal [], cached
    render("{{echo|hi}}\n", {}, parser)
    assert_equal ["echo"], cached
    assert_no_match(/\h{32}/, render("{{leak}}\n"))
  end

  test "templates that include each other" do
    assert_finishes { assert_match(/Template loop detected/, render("{{a}}\n")) }
  end

  test "templates can be used more than once" do
    assert_equal 2, render("{{echo|hi}} {{echo|hi}}\n").scan("hi").size
  end

  test "expansion size is limited" do
    data = "{{#capture:a|xxxx}}" + "{{#capture:a|{{a}}{{a}}}}" * 60 + "{{a}}\n"
    assert_finishes do
      html = render(data)
      assert_match(/expansion limit reached/, html)
      assert html.size < 5_000_000
    end
    assert_match(/expansion limit reached/, render("{{big}}\n", :max_expansion_size => 500))
    assert_no_match(/expansion limit reached/, render("{{big}}\n"))
  end

  test "expansion limit applies to each render" do
    wiki = TemplateParser.new(:data => "{{big}}\n", :max_expansion_size => 3000)
    3.times { assert_no_match(/limit reached/, wiki.to_html) }
  end

  test "pad length is limited" do
    assert_equal 500, render("{{#pad:x|50000000|y}}\n").scan(/[xy]/).size
    assert_match(/00007/, render("{{#pad:7|5|0}}\n"))
  end

  data("tags" => "<b>" * 2000, "tags with text" => "<b>x" * 2000, "links" => "[[" * 2000,
    "variables" => "{{a|" * 2000, "tables" => "{|\n|" * 2000, "heading" => "=" + " " * 20000 + "x",
    "comments" => "<!--" * 20000, "lists" => "*" * 2000 + " x", "angle brackets" => "<" * 50000,
    "attributes" => "<b " + "a " * 20000, "quotes" => "<b title=\"" * 3000, "parens" => "http://a.com/" + ")" * 50000,
    "expression" => "{{#expr:#{"(" * 20000}1#{")" * 20000}}}", "braces" => "{" * 5000)
  test "pathological input finishes" do |payload|
    assert_finishes { render("#{payload}\n") }
  end

  test "nesting is limited" do
    assert_equal 5, render("<b>" * 10 + "x" + "</b>" * 10 + "\n", :max_nesting => 5).scan("<b>").size
  end

  data(["{{#expr:5 mod 0}}", "{{#ifexpr:5 mod 0|a|b}}", "{{plural:1/0|a|b}}", "{{plural:5 mod 0|a|b}}", "{{#pad:x|5|}}",
    "{{#pad:a}}", "{{#pad}}", "{{#sub:abc}}", "{{#tag:}}", "{{#tag:b}}", "<source>x</source>", "<source lang=\"nope\">x</source>",
    "[[,|]]", "[[|]]", "[[:]]", "[]", "{{|a}}", "{{=}}", "{{a|=}}", "{{a=b:c}}", "{{a=b|c}}", "{{a=b|{{a}}", "{{{a=b|c=d}}}", "{{ns:}}",
    "<b =>x</b>", "{||}", "===A===\n==B==\n=C=\nx", "====A====\n==B==\n=C=\n=D=\nx",
    "\xff\xfe abc", "\xe9t\xe9".b, "caf\u00e9".b, "", "\u0000"].map.with_index { |x,i| ["#{i} #{x.inspect}", x] }.to_h)
  test "page text never raises" do |payload|
    [payload, payload + "\n".b.force_encoding(payload.encoding)].each { |data| assert_nothing_raised { render(data) } }
  end

  test "headings that go back up keep their order" do
    wiki = TemplateParser.new(:data => "===A===\n==B==\n=C=\nx\n==D==\ny\n")
    assert_equal %w(A B C D), wiki.to_html(:noedit => true).scan(/mw-headline" id="(\w)"/).flatten
    assert_equal "=C=\nx\n==D==\ny\n", wiki.get_section("C")
  end

  test "integer params" do
    assert_match(/5/, render("{{n}}\n", :params => { "n" => 5 }))
  end

  test "math without blahtex keeps the tex markup" do
    html = render("<math>f''(x) < a_{1}__b__</math>\n", :blahtex_path => "/nonexistent")
    assert_match(/<span class="math">\\\(f''\(x\) &lt; a_\{1\}__b__\\\)<\/span>/, html)
  end

  def with_script(body)
    file = Tempfile.new("script")
    file.write("#!/bin/sh\n#{body}\n")
    file.close
    File.chmod(0755, file.path)
    yield file.path
  ensure
    file.unlink
  end

  test "math with blahtex" do
    mathml = '<blahtex><mathml><markup><mi mathvariant="normal">x</mi><mo>&lt;</mo></markup></mathml><png><md5>abc</md5></png></blahtex>'
    with_script("cat > /dev/null; echo '#{mathml}'") do |path|
      html = render("<math>x<</math>\n", :blahtex_path => path)
      assert_match(/<math xmlns="http:\/\/www.w3.org\/1998\/Math\/MathML"><mi mathvariant="normal">x<\/mi><mo>&lt;<\/mo><\/math>/, html)
      assert_match(/<img src="\/m\/abc.png"/, render("<math>x</math>\n", :blahtex_path => path, :blahtex_html_prefix => "/m"))
    end
    with_script("cat > /dev/null; echo '<blahtex><error>&lt;SCRIPT></error></blahtex>'") do |path|
      assert_match(/Unable to parse MathML: &lt;SCRIPT&gt;/, render("<math>x</math>\n", :blahtex_path => path))
    end
  end

  test "source with a highlighter" do
    with_script('echo "args:$*"; cat') do |path|
      html = render("<source lang=\"ruby\">puts 1</source>\n", :highlight_path => path, :highlight_options => "--a 'b c'")
      assert_match(/<pre>args:--a b c -f --syntax ruby\s+puts 1/, html)
      assert_match(/x{100}/, render("<source lang=\"ruby\">#{"x" * 300_000}</source>\n", :highlight_path => path))
    end
  end

end

# encoding: utf-8
require File.expand_path(File.join(File.dirname(__FILE__),'test_helper'))

class WikiParser < WikiCloth::Parser
  url_for do |page|
    page
  end

  image_url_for do |url|
    File.join("/images/", url)
  end

  template do |template|
    case template
    when "noinclude"
      "<noinclude>hello world</noinclude><includeonly>testing</includeonly>"
    when "test"
      "busted"
    when "nowiki"
      "hello world"
    when "testparams"
      "{{{def|hello world}}} {{{1}}} {{{test}}} {{{nested|{{{2}}}}}}"
    when "spaceparams"
      "{{{first name}}}, {{{first_name}}}, {{{ name }}}"
    when "moreparamtest"
      "{{{{{test|bla}}|wtf}}}"
    when "loop"
      "{{loop}}"
    when "tablebegin"
      "<table>"
    when "tablemid"
      "<tr><td>test</td></tr>"
    when "tableend"
      "</table>"
    end
  end
  external_link do |url,text|
    "<a href=\"#{url}\" target=\"_blank\" class=\"exlink\">#{text.blank? ? url : text}</a>"
  end
end

class WikiClothTest < Test::Unit::TestCase

  test "a url should be automaticly linked" do
    wiki = WikiCloth::Parser.new(:data => "\n\n\nhttp://www.google.com/")
    data = wiki.to_html
    assert data.include?('<a href="http://www.google.com/">')
    wiki = WikiCloth::Parser.new(:data => "hello http://www.google.com/ world")
    data = wiki.to_html
    assert data.include?('<a href="http://www.google.com/">')
    wiki = WikiCloth::Parser.new(:data => "http://www.google.com/")
    data = wiki.to_html
    assert data.include?('<a href="http://www.google.com/">')
    wiki = WikiCloth::Parser.new(:data => "[https://github.com/repo/README.md README]")
    data = wiki.to_html
    assert_equal data, "\n<p><a href=\"https://github.com/repo/README.md\" target=\"_blank\">README</a></p>"
    assert data =~ /\>\s*README\s*\</
  end

  test "internal link fragments match the generated section ids" do
    wiki = WikiCloth::Parser.new(:data => "== Block Proposal ==\n[[#Block Proposal]]")
    doc = Nokogiri::HTML.fragment(wiki.to_html)
    assert_not_nil doc.at_css('[id="Block_Proposal"]')
    assert_equal "#Block_Proposal", doc.at_css("a[href^='#']")["href"]
    assert_equal "#Block Proposal", doc.at_css("a[href^='#']").text
  end

  test "internal links ignore spaces around section names" do
    wiki = WikiCloth::Parser.new(:data => "[[#Block Proposal |text]] [[# Block Proposal]]")
    links = Nokogiri::HTML.fragment(wiki.to_html).css("a")
    assert_equal ["#Block_Proposal", "#Block_Proposal"], links.map { |link| link["href"] }
    assert_equal ["text", "# Block Proposal"], links.map(&:text)
  end

  test "normalizing the fragment leaves the page name and link label alone" do
    wiki = WikiCloth::Parser.new(:data => "[[Other Page#Block  Proposal|read more]]")
    link = Nokogiri::HTML.fragment(wiki.to_html).at_css("a")
    assert_equal "Other%20Page#Block_Proposal", link["href"]
    assert_equal "read more", link.text
    assert_equal ["Other Page#Block  Proposal"], wiki.internal_links
  end

  test "headings keep their non-ascii characters in the section ids" do
    wiki = WikiCloth::Parser.new(:data => "__TOC__\n== 日本語 ==\na\n== 英語 ==\nb\n== Über uns ==\nc\n== 「例」の見出し ==\nd\n== 日本語 ==\ne")
    doc = Nokogiri::HTML.fragment(wiki.to_html)
    ids = ["日本語", "英語", "Über_uns", "「例」の見出し", "日本語-2"]
    assert_equal ids, doc.css(".mw-headline").map { |headline| headline["id"] }
    assert_equal ids.map { |id| "##{id.uri_escape}" }, doc.css("#toc li a").map { |link| link["href"] }
    assert_equal "== 英語 ==\nb\n", wiki.get_section("英語")
  end

  test "internal links match section ids with non-ascii characters" do
    wiki = WikiCloth::Parser.new(:data => "== Über uns ==\n[[#Über uns]]\n== 「例」の見出し ==\n[[#「例」の見出し]]")
    doc = Nokogiri::HTML.fragment(wiki.to_html)
    ids = doc.css(".mw-headline").map { |headline| "##{headline["id"].uri_escape}" }
    assert_equal ids, doc.css("p a").map { |link| link["href"] }
  end

  test "comments in headings are left out of the section ids" do
    wiki = WikiCloth::Parser.new(:data => "__TOC__\n== Setup <!-- メモ --> ==\na")
    doc = Nokogiri::HTML.fragment(wiki.to_html)
    assert_equal "Setup", doc.at_css(".mw-headline")["id"]
    assert_equal "#Setup", doc.at_css("#toc li a")["href"]
    assert_equal "== Setup <!-- メモ --> ==\na", wiki.get_section("Setup")
  end

  test "ascii punctuation is still left out of the section ids" do
    wiki = WikiCloth::Parser.new(:data => "== Q&A: what's new? (v1.2) ==\n== a-b_c ==")
    doc = Nokogiri::HTML.fragment(wiki.to_html)
    assert_equal ["QA_whats_new_v12", "ab_c"], doc.css(".mw-headline").map { |headline| headline["id"] }
  end

  test "formatting and links in headings are left out of the section ids" do
    headings = {
      "'''Bold''' and ''italic''" => "Bold_and_italic",
      "[[Page]]" => "Page",
      "[[Page|read more]]" => "read_more",
      "'''[[Page| label ]]'''s" => "labels",
      "[http://example.com/a?b=1&c=2 the site]" => "the_site",
      "[http://example.com]" => "httpexamplecom",
      "[mailto:me@example.com mail]" => "meexamplecom",
      "'''日本語'''" => "日本語",
      "Bold and italic" => "Bold_and_italic-2",
      "[[Help:Setup (Linux)|]]" => "Setup",
      "Setup" => "Setup-2",
      "[javascript://x y]" => "javascriptx_y",
      "<code>foo</code> [bar]" => "codefoocode_bar"
    }
    wiki = WikiCloth::Parser.new(:data => "__TOC__\n" + headings.keys.map { |heading| "== #{heading} ==\n" }.join)
    doc = Nokogiri::HTML.fragment(wiki.to_html)
    assert_equal headings.values, doc.css(".mw-headline").map { |headline| headline["id"] }
    assert_equal headings.values.map { |id| "##{id.uri_escape}" }, doc.css("#toc li a").map { |link| link["href"] }
    assert_equal "== [[Page|read more]] ==\n", wiki.get_section("read_more")
  end

  test "autolinking keeps html entities intact" do
    wiki = WikiCloth::Parser.new(:data => "<div>&amp; &gt;</div><pre>&amp; &lt;</pre> https://github.com/repo/README.md &gt; &amp;")
    data = wiki.to_html
    assert_equal "\n<p><div>&amp; &gt;</div><pre>&amp; &lt;</pre> <a href=\"https://github.com/repo/README.md\">https://github.com/repo/README.md</a> &gt; &amp;</p>", data
  end

  test "autolinking should not nest links" do
    wiki = WikiCloth::Parser.new(:data => "[http://www.google.com] [http://www.google.com see ''http://example.com''] http://example.org")
    data = wiki.to_html
    assert data.include?("<a href=\"http://www.google.com\" target=\"_blank\">http://www.google.com</a>")
    assert data.include?("<a href=\"http://www.google.com\" target=\"_blank\">see <i>http://example.com</i></a>")
    assert data.include?("<a href=\"http://example.org\">http://example.org</a>")
    assert_equal 3, data.scan("<a ").size
  end

  test "image url override" do
    wiki = WikiCloth::Parser.new(:data => "[[Image:test.jpg]]")
    data = wiki.to_html
    assert !data.include?("/images/test.jpg")
    assert data.include?("\"test.jpg\"")

    wiki = WikiParser.new(:data => "[[Image:test.jpg]]")
    data = wiki.to_html
    assert data.include?("/images/test.jpg")
  end

  test "empty inline table cells preserve column positions" do
    wiki = WikiParser.new(:data => "{|\n| A1 ||    || A3\n|-\n|B1||||B3\n|-\n|||C2||\n|}")
    cells = wiki.to_html.scan(/<td>(.*?)<\/td>/m).flatten.map(&:strip)
    assert_equal ["A1", "", "A3", "B1", "", "B3", "", "C2", ""], cells
  end

  test "wiki table attributes without quotes" do
    wiki = WikiParser.new(:data => "{| width=\"95%\"
!colspan=2 style=\"background-color:#ffebac;\"|Heading
|-
|hello||world
|}")
    data = wiki.to_html
    assert data.include?("<table width=\"95%\">")
    assert data.include?("colspan=\"2\"")
    assert data.include?("hello")
    assert data.include?("world")
  end

  test "link directly after table attributes stays in the content" do
    wiki = WikiParser.new(:data => "{|\n|+class=\"cap\"|[[Rome]]\n|-\n!class=\"head\"|[[Paris]]\n|-\n|class=\"cell\"|[[London]]||[[Oslo]]\n|}")
    data = wiki.to_html
    assert_match(/<caption class="cap"><a [^>]*>Rome<\/a><\/caption>/, data)
    assert_match(/<th class="head">\s*<a [^>]*>Paris<\/a>\s*<\/th>/, data)
    assert_match(/<td class="cell">\s*<a [^>]*>London<\/a>\s*<\/td>/, data)
    assert_match(/<td>\s*<a [^>]*>Oslo<\/a>\s*<\/td>/, data)
  end

  test "link directly after a double pipe at the start of a line stays in the cell" do
    wiki = WikiParser.new(:data => "{|\n|Name\n||[[Paris]]\n|}")
    assert_match(/<td>\s*<a [^>]*>Paris<\/a>\s*<\/td>/, wiki.to_html)
  end

  test "nested bold/italic markup" do
    wiki = WikiParser.new(:data => "''Mars goes around the Sun once in a Martian '''year''', or 1.88 Earth '''years'''.''")
    data = wiki.to_html
    assert data.include?("<i>Mars goes around the Sun once in a Martian <b>year</b>, or 1.88 Earth <b>years</b>.</i>")
  end

  test "math tag without blahtex" do
    wiki = WikiParser.new(:data => "<math>1+1=2</math>", :blahtex_path => "/nonexistent")
    assert wiki.to_html.include?("<span class=\"math\">\\(1+1=2\\)</span>")
  end

  test "urlencode" do
    wiki = WikiCloth::Parser.new(:data => "{{urlencode:a b&c/\u00e9-_.!~*()}}")
    assert wiki.to_html.include?("a%20b%26c%2F%C3%A9-_.!~*()")
  end

  test "source tag without a highlighter" do
    wiki = WikiCloth::Parser.new(:data => "<source lang=\"ruby\">puts 1</source>", :highlight_path => "/nonexistent")
    assert wiki.to_html =~ /<pre>.*puts.*<\/pre>/m
  end

  data("unknown" => ' lang="bash"', "empty" => ' lang=""', "missing" => "")
  test "source tag shows the code without a known language" do |lang|
    data = "<source#{lang}>echo \"$a\" < b && ''c'' [[d]] {{e}}</source>"
    # the highlighter must not be used, it does not know the language either
    html = WikiCloth::Parser.new(:data => data, :highlight_path => __FILE__).to_html
    assert_equal ["echo \"$a\" < b && ''c'' [[d]] {{e}}"], Nokogiri::HTML5.fragment(html).css("pre").map(&:inner_html).map { |x| CGI.unescapeHTML(x) }
    assert_no_match(/class="error"/, html)
  end

  test "source tag only drops an empty first line" do
    { "a = 1\n\nb = 2" => "a = 1\n\nb = 2", "\n  a = 1\n\nb = 2" => "  a = 1\n\nb = 2" }.each do |code, expected|
      html = WikiCloth::Parser.new(:data => "<source lang=\"ruby\">#{code}</source>", :highlight_path => "/nonexistent").to_html
      assert html.include?("<pre>#{expected}</pre>"), html
    end
  end

  test "custom external_link handler with no link text" do
    wiki = WikiParser.new(:data => "[http://www.google.com]")
    assert wiki.to_html.include?("<a href=\"http://www.google.com\" target=\"_blank\" class=\"exlink\">")
  end

  test "uc lc ucfirst lcfirst" do
    wiki = WikiParser.new(:data => "{{uc:hello}} -- {{lc:BOO}} -- {{ucfirst:john}} -- {{lcfirst:TEST}}")
    data = wiki.to_html
    assert data =~ /HELLO/
    assert data !~ /hello/
    assert data =~ /boo/
    assert data !~ /BOO/
    assert data =~ /John/
    assert data !~ /john/
    assert data =~ /tEST/
    assert data !~ /TEST/
  end

  test "plural parser function" do
    wiki = WikiParser.new(:data => "{{plural:1|is|are}}")
    data = wiki.to_html
    assert data =~ /is/

    wiki = WikiParser.new(:data => "{{plural:2|is|are}}")
    data = wiki.to_html
    assert data =~ /are/

    wiki = WikiParser.new(:data => "{{plural:14/2|is|are}}")
    data = wiki.to_html
    assert data =~ /are/

    wiki = WikiParser.new(:data => "{{plural:14/2-6|is|are}}")
    data = wiki.to_html
    assert data =~ /is/
  end

  test "ifexpr parser function" do
    { "1 > 2" => "no", "2 > 1" => "yes", "1 < 2" => "yes", "2 = 2" => "yes", "2 != 2" => "no",
      "0" => "no", "3 - 3" => "no", "5" => "yes", "nonsense" => "no", "" => "no" }.each do |expr,expected|
      wiki = WikiParser.new(:data => "{{#ifexpr:#{expr}|yes|no}}\n")
      assert_equal "<p>#{expected}</p>", wiki.to_html.strip, expr
    end
  end

  test "parser functions on multiple lines" do
    wiki = WikiParser.new(:data => "{{
    #if:
    |hello world
    |{{
      #if:test
      |boo
      |
      }}
    }}")
    data = wiki.to_html
    assert data =~ /boo/
  end

  test "wiki variables" do
    wiki = WikiParser.new(:data => "{{PAGENAME}}", :params => { "PAGENAME" => "Main_Page" })
    data = wiki.to_html
    assert data =~ /Main_Page/
  end

  test "references" do
    wiki = WikiParser.new(:data => "hello <ref name=\"test\">This is a reference</ref> world <ref name=\"test\"/>")
    data = wiki.to_html
    assert data !~ /This is a reference/
    assert data =~ /sup/
    assert data =~ /cite_ref-test_1-0/
    assert data =~ /cite_ref-test_1-1/

    wiki = WikiParser.new(:data => "hello <ref name=\"test\">This is a reference</ref> world <ref name=\"test\"/>\n==References==\n<references/>")
    data = wiki.to_html
    assert data =~ /This is a reference/

    # reference groups
    wiki = WikiParser.new(:data => "hello <ref>one</ref><ref>two</ref><ref group=\"other\">three</ref><ref>four</ref>\n==References==\n<references/>")
    data = wiki.to_html
    assert data =~ /one/
    assert data =~ /two/
    assert data !~ /three/
    assert data =~ /four/

    wiki = WikiParser.new(:data => "hello <ref>one</ref><ref>two</ref><ref group=\"other\">three</ref><ref>four</ref>\n==References==\n<references group=\"other\"/>")
    data = wiki.to_html
    assert data !~ /one/
    assert data !~ /two/
    assert data =~ /three/
    assert data !~ /four/
  end

  test "localised language names" do
    wiki = WikiParser.new(:data => "{{#language:de}}", :locale => :de)
    assert wiki.to_html =~ /Deutsch/

    wiki = WikiParser.new(:data => "{{#language:de}}", :locale => :en)
    assert wiki.to_html =~ /German/
  end

  test "localised behavior switches" do
    wiki = WikiParser.new(:data => "==test==", :locale => :de)
    assert wiki.to_html =~ /Bearbeiten/
    wiki = WikiParser.new(:data => "__ABSCHNITTE_NICHT_BEARBEITEN__\n==test==")
    data = wiki.to_html
    assert data =~ /edit/
    wiki = WikiParser.new(:data => "__ABSCHNITTE_NICHT_BEARBEITEN__\n==test==", :locale => :de)
    data = wiki.to_html
    assert data !~ /ABSCHNITTE_NICHT_BEARBEITEN/
    assert data !~ /Bearbeiten/
  end

  test "namespace localisation" do
    assert WikiCloth::Parser.localise_ns("File") == "File"
    assert WikiCloth::Parser.localise_ns("Image") == "File"
    assert WikiCloth::Parser.localise_ns("Datei") == "File"
    assert WikiCloth::Parser.localise_ns("File",:de) == "Datei"
    wiki = WikiParser.new(:data => "{{ns:File}}", :locale => :de)
    assert wiki.to_html =~ /Datei/

    wiki = WikiParser.new(:data => "{{ns:Image}}", :locale => :de)
    assert wiki.to_html =~ /Datei/
  end

  test "headings inside of pre tags" do
    wiki = WikiParser.new(:data => "<pre>\n\n== heading ==\n\n</pre>")
    data = wiki.to_html
    assert data !~ /h2/
  end

  test "math tag" do
    wiki = WikiParser.new(:data => "<math>1-\frac{k}{|E(G_j)|}</math>")
    begin
      data = wiki.to_html
      assert true
    rescue
      assert false
    end
  end

  test "links and references" do
    wiki = WikiCloth::Parser.new(:data => File.open(File.join(File.dirname(__FILE__), '../sample_documents/george_washington.wiki'), READ_MODE) { |f| f.read })
    data = wiki.to_html
    assert wiki.external_links.size == 38
    assert wiki.references.size == 76
    assert wiki.internal_links.size == 432 #322
    assert wiki.categories.size == 27
    assert wiki.languages.size == 101
  end
 
  test "links with imbedded links" do
    wiki = WikiParser.new(:data => "[[Datei:Schulze and Gerard 01.jpg|miniatur|Klaus Schulze während eines Konzerts mit [[Lisa Gerrard]]]] hello world")
    data = wiki.to_html
    assert data =~ /Lisa Gerrard/
  end
 
  test "links with trailing letters" do
    wiki = WikiParser.new(:data => "[[test]]s [[rawr]]alot [[some]]thi.ng [[a]] space")
    data = wiki.to_html
    assert data =~ /tests/
    assert data =~ /href="test"/
    assert data =~ /rawralot/
    assert data !~ /something/
    assert data !~ /aspace/
  end

  test "piped links with trailing letters" do
    wiki = WikiParser.new(:data => "[[a|b]]c [[b|c]]d<nowiki>e</nowiki>")
    data = wiki.to_html
    assert data =~ /bc/
    assert data =~ /href="a"/
    assert data =~ /cd/
    assert data !~ /cde/
  end

  test "Embedded images with no explicit title" do
    wiki = WikiParser.new(:data => "[[Image:Rectangular coordinates.svg|left|thumb|250px]]")
    test = true
    begin
      data = wiki.to_html
    rescue
      test = false 
    end
    assert test == true
  end

  test "First item in list not created when list is preceded by a heading" do
    wiki = WikiParser.new(:data => "=Heading=\n* One\n* Two\n* Three")
    data = wiki.to_html
    assert data !~ /\*/
  end

  test "behavior switch should not show up in the html output" do
    wiki = WikiParser.new(:data => "__NOTOC__hello world")
    data = wiki.to_html
    assert data !~ /TOC/
  end

  test "template vars should not be parsed inside a pre tag" do
    wiki = WikiCloth::Parser.new(:data => "<pre>{{{1}}}</pre>")
    data = wiki.to_html
    assert data =~ /\{\{\{1\}\}\}/
  end

  test "[[ links ]] should not work inside pre tags" do
    data = <<EOS 
Now instead of calling WikiCloth::Parser directly call your new class.

<pre>  @wiki = WikiParser.new({
    :params => { "PAGENAME" => "Testing123" },
    :data => "[[test]] {{hello|world}} From {{ PAGENAME }} -- [www.google.com]"
  })

  @wiki.to_html</pre>
EOS
    wiki = WikiCloth::Parser.new(:data => data)
    data = wiki.to_html
    assert data !~ /href/
    # The code before the blank line is kept, with wiki markup unexpanded.
    assert data.include?("[[test]]")
    assert data.include?("{{hello|world}}")
    assert data.include?("@wiki.to_html")
  end

  test "auto pre at end of document" do
    wiki = WikiParser.new(:data => "test\n\n hello\n world\nend")
    data = wiki.to_html
    assert data =~ /hello/
    assert data =~ /world/

    wiki = WikiParser.new(:data => "test\n\n hello\n world")
    data = wiki.to_html
    assert data =~ /hello/
    assert data =~ /world/
  end

  test "template params" do
    wiki = WikiParser.new(:data => "{{testparams|test|test=bla|it worked|bla=whoo}}\n")
    data = wiki.to_html
    assert data =~ /hello world/
    assert data =~ /test/
    assert data =~ /bla/
    assert data =~ /it worked/ # nested default param

    wiki = WikiParser.new(:data => "{{moreparamtest|p=othervar}}")
    data = wiki.to_html
    assert data =~ /wtf/

    wiki = WikiParser.new(:data => "{{moreparamtest|p=othervar|busted=whoo}}")
    data = wiki.to_html
    assert data =~ /whoo/
  end

  test "template params with spaces in the name" do
    wiki = WikiParser.new(:data => "{{spaceparams|first_name=Bob|name=Lee|first name=Ann}}")
    assert_equal "\n<p>Ann, Bob, Lee</p>", wiki.to_html
  end
  
  test "table spanning template" do
    wiki = WikiParser.new(:data => "{{tablebegin}}{{tablemid}}{{tableend}}")
    data = wiki.to_html
    
    assert data =~ /test/
  end

  test "horizontal rule" do
    wiki = WikiParser.new(:data => "----\n")
    data = wiki.to_html
    assert data =~ /hr/
  end

  test "template loops" do
    wiki = WikiParser.new(:data => "{{#iferror:{{loop}}|loop detected|wtf}}")
    data = wiki.to_html
    assert data =~ /loop detected/
  end

  test "input with no newline" do
    wiki = WikiParser.new(:data => "{{test}}")
    data = wiki.to_html
    assert data =~ /busted/
  end

  test "nested lists" do
    wiki = WikiParser.new(:data => "# one\n#* eee\n#* eee\n# two\n# three")
    data = wiki.to_html
    assert data.include?("<ol><li>one<ul><li>eee</li><li>eee</li></ul></li><li>two</li><li>three</li></ol>")
  end

  test "lists" do
    wiki = WikiParser.new(:data => "* item 1\n* item 2\n* item 3\n")
    data = wiki.to_html
    assert data =~ /ul/
    count = 0
    # should == 6.. 3 <li>'s and 3 </li>'s
    data.gsub(/li/) { |ret|
      count += 1
      ret
    }
    assert_equal count.to_s, "6"
  end

  test "definition lists" do
    wiki = WikiParser.new(:data => ";definition term\n:definition data")
    data = wiki.to_html
    puts data
    assert data.include?("<dl><dt>definition term</dt><dd>definition data</dd></dl>")
  end

  test "single-line definition lists" do
    wiki = WikiParser.new(:data => "; term : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt>term</dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => ";term:definition")
    data = wiki.to_html
    assert data.include?("<dl><dt>term</dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; term :")
    data = wiki.to_html
    assert data.include?("<dl><dt>term</dt><dd></dd></dl>")

    wiki = WikiParser.new(:data => "; term : def : extra")
    data = wiki.to_html
    assert data.include?("<dl><dt>term</dt><dd>def : extra</dd></dl>")

    wiki = WikiParser.new(:data => "; a < b : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt>a &lt; b</dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; [draft : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt>&#91;draft</dt><dd>definition</dd></dl>")
  end

  test "single-line definition lists keep colons in links, urls, templates and html" do
    wiki = WikiParser.new(:data => "; [[Foo:Bar]] : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt><a href=\"./foo:Bar\">Foo:Bar</a></dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; http://example.com : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt>http://example.com</dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; http://example.com: definition")
    data = wiki.to_html
    assert data.include?("<dl><dt>http://example.com</dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; http://example.com:8080/a:b : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt>http://example.com:8080/a:b</dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; mailto: definition")
    data = wiki.to_html
    assert data.include?("<dl><dt>mailto</dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; mailto:foo@example.com : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt>mailto:foo@example.com</dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; [http://example.com/a:b link] : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt><a href=\"http://example.com/a:b\" target=\"_blank\" class=\"exlink\">link</a></dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; {{lc:ABC}} : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt>abc</dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; <span title=\"a:b\">term</span> : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt><span title=\"a:b\">term</span></dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; <span>a:b</span> : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt><span>a:b</span></dt><dd>definition</dd></dl>")
  end

  test "nested single-line definition lists" do
    wiki = WikiParser.new(:data => "*; term : definition")
    data = wiki.to_html
    assert data.include?("<ul><li><dl><dt>term</dt><dd>definition</dd></dl></li></ul>")

    wiki = WikiParser.new(:data => "*#; apple : fruits")
    data = wiki.to_html
    assert data.include?("<ul><li><ol><li><dl><dt>apple</dt><dd>fruits</dd></dl></li></ol></li></ul>")

    wiki = WikiParser.new(:data => "*; apple : fruit\n*; banana : fruit")
    data = wiki.to_html
    assert data.include?("<ul><li><dl><dt>apple</dt><dd>fruit</dd><dt>banana</dt><dd>fruit</dd></dl></li></ul>")
  end

  test "single-line definition list edge cases" do
    wiki = WikiParser.new(:data => "; term <br> : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt>term <br /></dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; <span>term : definition</span>")
    data = wiki.to_html
    assert data.include?("<dl><dt><span>term : definition</span></dt></dl>")

    wiki = WikiParser.new(:data => ";; term : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt><dl><dt>term</dt><dd>definition</dd></dl></dt></dl>")

    wiki = WikiParser.new(:data => "; : definition")
    data = wiki.to_html
    assert data.include?("<dl><dt></dt><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; Foo: Bar\n: definition")
    data = wiki.to_html
    assert data.include?("<dl><dt>Foo</dt><dd>Bar</dd><dd>definition</dd></dl>")

    wiki = WikiParser.new(:data => "; a </3 : definition > b")
    data = wiki.to_html
    assert data.include?("<dl><dt>a &lt;/3</dt><dd>definition > b</dd></dl>")
  end

  test "noinclude and includeonly tags" do
    wiki = WikiParser.new(:data => "<noinclude>main page</noinclude><includeonly>never seen</includeonly>{{noinclude}}\n")
    data = wiki.to_html
    assert data =~ /testing/
    assert data =~ /main page/
    assert !(data =~ /never seen/)
    assert !(data =~ /hello world/)
  end

  test "bold/italics" do
    wiki = WikiParser.new(:data => "test ''testing'' '''123''' '''''echo'''''\n")
    data = wiki.to_html
    assert data =~ /<i>testing<\/i>/
    assert data =~ /<b>123<\/b>/
    assert data =~ /<i><b>echo<\/b><\/i>/
  end

  test "sanitize html" do
    wiki = WikiParser.new(:data => "<pre>&lt;test</pre><script type=\"text/javascript\" src=\"bla.js\"></script>\n<a href=\"test.html\" onmouseover=\"alert('hello world');\">test</a>\n")
    data = wiki.to_html
    assert !(data =~ /<script/)
    assert !(data =~ /onmouseover/)
  end

  test "nowiki and code tags" do
    wiki = WikiParser.new(:data => "<nowiki>{{test}}</nowiki><code>{{test}}</code>{{nowiki}}\n")
    data = wiki.to_html
    assert !(data =~ /busted/)
    assert data =~ /hello world/
  end

  test "disable edit stuff" do
    wiki = WikiParser.new(:data => "= Hallo =")
    data = wiki.to_html
    assert data =~ /editsection/

    data = wiki.to_html(:noedit => true)
    assert data !~ /editsection/
  end

  test "render toc" do
    wiki = WikiCloth::WikiCloth.new({:data => "=A=\n=B=\n=C=\n=D="})
    data = wiki.render
    assert data =~ /A/
  end

  test "table after paragraph" do
    wiki = WikiCloth::WikiCloth.new({:data => "A\n{|style=""\n|\n|}"})
    data = wiki.render
    assert data =~ /table/
  end

  test "pre trailing newlines" do
    wiki = WikiCloth::WikiCloth.new({:data => "A\n B\n\n\n\nC"})
    data = wiki.render
    assert_equal data, "\n<p>A\n</p>\n<p><pre> B\n</pre>\n</p>\n\n\n\n<p>C</p>"
  end

  test "pre at eof" do
    wiki = WikiCloth::WikiCloth.new({:data => "A\n B\n"})
    data = wiki.render
    assert_equal data, "\n<p>A\n</p>\n<p><pre> B\n</pre>\n</p>"
  end

  test "empty item in toc" do
    wiki = WikiCloth::WikiCloth.new({:data => "__TOC__\n=A="})
    data = wiki.render
    assert data.include?("<table id=\"toc\" class=\"toc\" summary=\"Contents\"><tr><td>\n<div id=\"toctitle\"><h2>Table of Contents</h2></div>\n<ul><li><a href=\"#A\">A</a></li></ul>\n</td></tr></table>")
  end

  test "escaped block keeps first lines when code starts on the opening tag line" do
    %w[pre code nowiki].each do |tag|
      wiki = WikiCloth::Parser.new(:data => "<#{tag}>require 'rubygems'\nrequire 'rake'\n\nrequire 'bundler'</#{tag}>")
      data = wiki.to_html
      assert data.include?("require 'rubygems'"), "#{tag} dropped its first line: #{data.inspect}"
      assert data.include?("require 'rake'"), "#{tag} dropped its second line: #{data.inspect}"
      assert data.include?("require 'bundler'"), "#{tag} dropped the line after the blank line: #{data.inspect}"
    end
  end

  test "pre at beginning" do
    wiki = WikiCloth::WikiCloth.new({:data => " A"})
    data = wiki.render
    assert_equal data, "\n\n<p><pre> A\n</pre>\n</p>"
  end

  test "toc declared as list" do
    wiki = WikiCloth::WikiCloth.new({:data => "__TOC__\n=A=\n==B==\n===C==="})
    data = wiki.render
    assert data.include?("<table id=\"toc\" class=\"toc\" summary=\"Contents\"><tr><td>\n<div id=\"toctitle\"><h2>Table of Contents</h2></div>\n<ul><li>\n<a href=\"#A\">A</a><ul><li>\n<a href=\"#B\">B</a><ul><li><a href=\"#C\">C</a></li></ul>\n</li></ul>\n</li></ul>\n</td></tr></table>")
  end

  test "toc numbered" do
    wiki = WikiCloth::WikiCloth.new({:data => "=A=\n=B=\n==C==\n==D==\n===E===\n===F===\n====G====\n====H====\n==I==\n=J=\n=K=\n===L===\n===M===\n====N====\n====O===="})
    data = wiki.render(:noedit => true, :toc_numbered => true)
    assert data.include?("<table id=\"toc\" class=\"toc\" summary=\"Contents\"><tr><td>\n<div id=\"toctitle\"><h2>Table of Contents</h2></div>\n<ul>\n<li><a href=\"#A\">1 A</a></li>\n<li>\n<a href=\"#B\">2 B</a><ul>\n<li><a href=\"#C\">2.1 C</a></li>\n<li>\n<a href=\"#D\">2.2 D</a><ul>\n<li><a href=\"#E\">2.2.1 E</a></li>\n<li>\n<a href=\"#F\">2.2.2 F</a><ul>\n<li><a href=\"#G\">2.2.2.1 G</a></li>\n<li><a href=\"#H\">2.2.2.2 H</a></li>\n</ul>\n</li>\n</ul>\n</li>\n<li><a href=\"#I\">2.3 I</a></li>\n</ul>\n</li>\n<li><a href=\"#J\">3 J</a></li>\n<li>\n<a href=\"#K\">4 K</a><ul><ul>\n<li><a href=\"#L\">4.1 L</a></li>\n<li>\n<a href=\"#M\">4.2 M</a><ul>\n<li><a href=\"#N\">4.2.1 N</a></li>\n<li><a href=\"#O\">4.2.2 O</a></li>\n</ul>\n</li>\n</ul></ul>\n</li>\n</ul>\n</td></tr></table>")
  end
end

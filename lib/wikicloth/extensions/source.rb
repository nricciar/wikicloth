begin
  require 'pygments.rb'
rescue LoadError
end

require 'open3'
require 'shellwords'

module WikiCloth
  class SourceExtension < Extension

    VALID_LANGUAGES = [ 'as','applescript','arm','asp','asm','awk','bat','bibtex','bbcode','bison','lua',
      'bms','boo','c','c++','cc','cpp','cxx','h','hh','hpp','hxx','clojure','cbl','cob','cobol','cfc','cfm',
      'coldfusion','csharp','cs','css','d','diff','patch','erlang','erl','hrl','go','hs','haskell','html',
      'htm','xml','xhtml','httpd','js','javascript','matlab','m','perl','cgi','pl','plex','plx','pm','php',
      'php3','php4','php5','php6','python','py','ruby','rb' ]

    # <source lang="language">source code</source>
    #
    # Shown as plain text if the language is missing or unknown, or if there is
    # no highlighter.
    #
    element 'source', :skip_html => true, :run_globals => false do |buffer|

      highlight_path = @options[:highlight_path] || '/usr/bin/highlight'
      highlight_options = @options[:highlight_options] || '--inline-css'

      # without an empty first line
      content = buffer.element_content.sub(/\A[ \t]*\r?\n/, '')
      error = nil

      lang = buffer.element_attributes['lang'].to_s.strip.downcase

      if !VALID_LANGUAGES.include?(lang) || !(defined?(Pygments) || File.exist?(highlight_path))
        # quotes are escaped as well, '' is wiki markup
        content = Sanitizer.escape(content).gsub("'", '&#39;')
      elsif defined?(Pygments)
        begin
          # inline styles, style elements do not survive the sanitizer
          content = Pygments.highlight(content, :lexer => lang, :options => { :noclasses => true }).gsub(/<\/?pre[^>]*>/, '')
        rescue => err
          error = Sanitizer.escape(err.message)
        end
      else
        begin
          highlight_options = Shellwords.split(highlight_options) unless highlight_options.is_a?(Array)
          content, _ = Open3.capture2(highlight_path, *highlight_options, '-f', '--syntax', lang, :stdin_data => "#{content}\n")
        rescue => err
          error = Sanitizer.escape(err.message)
        end
      end

      if error.nil?
        "<pre>#{content}</pre>"
      else
        "<span class=\"error\">#{error}</span>"
      end
    end

  end
end

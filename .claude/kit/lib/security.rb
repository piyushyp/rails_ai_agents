# frozen_string_literal: true

require_relative "output"

module Kit
  # A static scan of the application's code for the sinks the API risks of the OWASP API Top 10 depend on.
  # It reports where each one is; it never decides that a call is unsafe. The review (security-audit) and a person decide.
  # Rules behind each sink: .claude/rules/api-security.md; coverage: docs/security/api-security-coverage.md.
  class Security
    include Output

    LIMIT = 40
    DEFAULT = %w[app lib config].freeze
    SOURCE = /\.(rb|erb|rake|js)\z/
    SINKS = [
      [/\bURI\.open\b|(?<![\w.])open\(/, "fetches or opens a path", "API7, API10: an outbound fetch from input needs an allowlist of hosts"],
      [/Net::HTTP\.(get|post|start)|Faraday\.(get|post)|HTTParty\.|RestClient\.|Typhoeus\./, "outbound HTTP call", "API10: set a timeout; API7: check the host when it comes from input"],
      [/redirect_to\s+.*params/, "redirect to a value from the request", "open redirect: allow only known targets"],
      [/\.(safe_)?constantize\b/, "class named from a string", "a name from input must be allowlisted"],
      [/\b(public_)?send\(\s*params/, "method named from the request", "call only allowlisted methods"],
      [/YAML\.load\b|Marshal\.load\b/, "unsafe deserialization", "use YAML.safe_load; never Marshal on input"],
      [/\bpermit!|permit_all/, "all parameters permitted", "API3: list the fields explicitly"],
      [/\.(update|new|create|assign_attributes)(_attributes)?\(\s*params\b/, "parameters bound without permit", "API3 mass assignment: bind permitted attributes only"],
      [/skip_before_action\s+:verify_authenticity_token/, "CSRF check skipped", "confirm the endpoint authenticates by token"],
      [/\.html_safe\b|\braw\s|<%==/, "output not escaped", "XSS: escape or sanitize the value"],
      [/\bsystem\(|\bexec\(|\bspawn\(|\bOpen3\.|\bIO\.popen\b|%x\(|\x60/, "shell command", "command injection: pass arguments as an array; never a string built from input"],
      [/(?<![\w.])(instance_|class_|module_)?eval[ (]|\bconstantize\b/, "code or class named from a string", "eval and constantize on input are unsafe: allowlist the names"],
      [/render\s+inline:|ERB\.new\(/, "template built in code", "template injection: render a fixed template, never input"],
      [/\bsend_file\b|\bFile\.(read|open|readlines|binread)\(.*params|(?<![\w.])(require|load)\b.*\bparams\b/, "file read or loaded by a path from the request", "path traversal and file inclusion: look the file up by id, never by path"],
      [/Nokogiri::XML\((?!.*NONET)/, "XML parsed without NONET", "XXE: parse with NONET, or refuse entity expansion"],
      [/\bheaders\[.*\]\s*=.*params/, "response header set from input", "CRLF injection: reject line breaks in header values"],
      [/\b(where|order|find_by_sql|pluck|joins|group|having)\(\s*["'][^\n]*#\{|\.order\(\s*params/, "query built from a string or from input", "SQL injection: use placeholders; sort columns come from an allowlist"],
      [/\bcookies(\.signed|\.encrypted)?(\.permanent)?\[[^\]]+\]\s*=/, "cookie set", "cookie flags: httponly, secure and same_site must be set"],
      [/\b(token|otp|code|secret|nonce)\w*\s*=.*\b(rand|Random\.new|Time\.now)\b/, "token from a predictable source", "use SecureRandom or a digest-backed generator"],
      [/\bsession\[:user_id\]\s*=/, "session set without a reset", "session fixation: call reset_session before storing the user"],
      [/target=["']_blank["']|target:\s*["']_blank["']/, "link opens a new tab", "reverse tabnabbing: the same tag needs rel=noopener"],
      [/\.innerHTML\s*=|insertAdjacentHTML|document\.write\(/, "HTML written from script", "DOM XSS: set textContent, or sanitize first"],
      [/(localStorage|sessionStorage)\.setItem/, "browser storage written", "no token in browser storage; the session lives in the httponly cookie"],
      [/Digest::(MD5|SHA1)\b/, "weak hash", "use has_secure_password (bcrypt) for passwords; SHA-256 otherwise"],
      [/(api[_-]?key|secret|password|token)\w*\s*[:=]\s*["'][A-Za-z0-9\/+_\-]{16,}["']/i, "secret written in code", "move it to Rails credentials or the environment"],
      [/origins\(?\s*["']\*["']/, "CORS open to every origin", "list the allowed origins"],
      [/unsafe-(inline|eval)/, "CSP allows inline or eval scripts", "remove unsafe-inline and unsafe-eval"],
      [/render\s+json:\s*@?\w+(\.all)?\s*(\)|$)/, "whole record returned as JSON", "API3: render an explicit list of fields"],
      [/consider_all_requests_local\s*=\s*true|show_exceptions\s*=\s*(true|:all)/, "verbose errors set", "must be off in production"],
      [/password\s*[:=]\s*["'](admin|password|123456|changeme)["']/i, "default password", "remove it; create accounts with a generated password"],
      [/src=["']http:\/\//, "asset loaded over http", "mixed content: use https"],
      [/\bskip_forgery_protection\b/, "forgery protection skipped", "CSRF: keep it on; a token-authenticated API route says why in a comment"],
      [/JWT\.decode\((?!.*algorithms)/, "JWT decoded without an algorithm list", "JWT: pin the algorithm; never accept none"],
      [/secure:\s*false/, "cookie without the secure flag", "cookie flags: secure and httponly must be on"],
      [/\bpublic:\s*true\b|public-read/, "file or bucket made public", "insecure object storage: keep it private; use signed URLs"],
      [/\brequest\.host\b|host:\s*request\./, "host taken from the request", "host header: build URLs from configuration"],
      [/render\s*(template:|partial:)?\s*params\[/, "template chosen from the request", "forward: render a fixed template; allowlist the names"],
      [/File\.join\(.*params/, "path built from the request", "path traversal: look the file up by id"],
      [/__proto__|constructor\.prototype|Object\.assign\(|deepMerge\(/, "prototype or deep merge", "prototype pollution: merge only allowlisted keys"],
      [/window\.open\((?!.*noopener)/, "window opened without noopener", "reverse tabnabbing: pass noopener"],
      [/render.*\b(e|exception)\.message\b/, "error message shown to the user", "improper error handling: show a generic message; log the details"],
      [/\.(xpath|at_xpath)\(.*#\{/, "XPath built from a string", "XPath injection: bind variables; never interpolate"],
      [/unsafe_load|JSON\.load\(|create_additions:\s*true/, "object-building loader", "deserialization: YAML.safe_load and JSON.parse only"],
      [/\bconst_get\(|\bconst_get\b.*params/, "constant named from the request", "allowlist the class names"],
      [/verify:\s*false|verify_mode\s*=\s*OpenSSL::SSL::VERIFY_NONE|VERIFY_NONE|ssl_verify\s*=\s*false/, "TLS certificate check disabled", "keep certificate verification on"],
      [/["']\/tmp\/|Tempfile\.new\(.*params/, "fixed or guessable temp path", "use Tempfile or Dir.mktmpdir"],
      [/Zip::(File|InputStream)|ZipFile|\bunzip\b|\buntar\b|Minitar|\.extract\(/, "archive extracted", "zip slip: check each entry stays in the target; limit total size"],
      [/\b(logger|Rails\.logger|log)\.(debug|info|warn|error)\b.*\b(password|token|secret|authorization|api_key)\b/i, "secret written to the log", "filter it: config.filter_parameters, and log without the value"],
      [/config\.log_level\s*=\s*:debug/, "debug logging set", "debug logging is off in production"],
      [/\((\.\*|\.\+|\[[^\]]*\]\+)\)\+/, "nested quantifier in a regex", "ReDoS: remove the nested repeat; limit the input length"],
      [/File\.exist\?.*File\.(open|write|read)\b/, "check then use of a file", "race: open the file once and handle the error"],
      [/render.*\b(backtrace|e\.message)\b|backtrace\.join/, "backtrace or error message in a response", "improper error handling: a generic message to the user"],
      [/skip_before_action\s+:(authenticate|authorize|require_login|require_user)/, "authentication skipped for an action", "confirm the action is public on purpose; say why in a comment"],
      [/\.(find|find_by!?)\(\s*params\[:id\]\)(?!.*(authorize|policy|current_user|owner))/, "object loaded by id from the request", "IDOR: check it belongs to the caller (authorize or an owner scope)"],
      [/AKIA[0-9A-Z]{16}|gh[pousr]_[0-9A-Za-z]{36,}|sk_live_[0-9A-Za-z]{24,}|xox[baprs]-[0-9A-Za-z-]{10,}|AIza[0-9A-Za-z_\-]{35}|BEGIN (RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY/, "secret key or token shape in code", "rotate it; move the value to credentials"]
    ].freeze

    # Sinks that apply only when the application's Gemfile has the gem: [gem, pattern, sink, risk].
    CONDITIONAL = [
      ["net-ldap", /(Net::LDAP|ldap).*#\{/, "LDAP filter built from a string", "LDAP injection: escape the input with a library; allowlist it"],
      ["mongoid", /\b(where|find|find_by)\(\s*params/, "query taken from the request as a hash", "NoSQL injection: cast to a string; reject operators such as $ne"],
      ["mongo", /\b(where|find|find_by)\(\s*params/, "query taken from the request as a hash", "NoSQL injection: cast to a string; reject operators such as $ne"]
    ].freeze
    HELP = <<~TEXT
      usage: #{BIN} security [path ...]
        path  files or directories to scan; default: app, lib and config
      output: each place where the code uses a sink the API risks depend on: location, sink and the risk to read for
      exit: 0 always. The scan reports; security-audit and a person decide
      examples:
        #{BIN} security
        #{BIN} security app/controllers
    TEXT

    def initialize(out:, runner:, root:)
      @out = out
      @root = root
    end

    def run(args)
      return usage(HELP) if args.include?("--help")

      flag = args.find { |arg| arg.start_with?("-") }
      return unknown_flag(flag, "security", []) if flag

      files = (args.empty? ? DEFAULT : args).flat_map { |path| source_files(path) }.uniq.sort
      @sinks = SINKS + conditional_sinks
      findings = files.flat_map { |file| scan(file) }
      findings += application_checks if args.empty?
      @out.puts "security: #{findings.length} finding#{'s' unless findings.length == 1} in #{files.length} file#{'s' unless files.length == 1}"
      @out.puts "count: #{LIMIT} of #{findings.length} total" if findings.length > LIMIT
      table("findings", %w[location sink risk], findings.first(LIMIT)) unless findings.empty?
      0
    end

    private

    def gemfile
      path = File.join(@root, "Gemfile")
      File.exist?(path) ? File.read(path) : ""
    end

    def conditional_sinks
      CONDITIONAL.select { |gem_name, *| gemfile.match?(/gem\s+["']#{gem_name}["']/) }.map { |entry| entry.drop(1) }
    end

    # Checks on the application's settings, run on the default scan only. Skipped when the root is not a Rails application.
    def application_checks
      return [] unless File.exist?(File.join(@root, "config/application.rb"))

      findings = []
      production = File.join(@root, "config/environments/production.rb")
      if File.exist?(production)
        text = File.read(production)
        findings << ["config/environments/production.rb:1", "force_ssl not set", "transport: set config.force_ssl = true"] unless text.match?(/config\.force_ssl\s*=\s*true/)
        findings << ["config/environments/production.rb:1", "config.hosts not set", "host header: list the allowed hosts"] unless text.match?(/config\.hosts/)
      end
      unless File.exist?(File.join(@root, "config/initializers/content_security_policy.rb"))
        findings << ["config/initializers", "no content security policy file", "CSP missing: add the initializer with default-src 'self'"]
      end
      if gemfile.match?(/gem\s+["']graphql["']/) && !graphql_limits?
        findings << ["Gemfile", "GraphQL without a depth or complexity limit", "GraphQL: set max_depth or max_complexity; turn introspection off in production"]
      end
      findings
    end

    def graphql_limits?
      Dir.glob(File.join(@root, "{app,config}/**/*.rb")).any? { |file| File.read(file).match?(/max_depth|max_complexity/) }
    end

    def source_files(path)
      full = File.join(@root, path)
      return [] unless File.exist?(full)
      return [path] if File.file?(full)

      Dir.glob("**/*", base: full).select { |name| name.match?(SOURCE) && File.file?(File.join(full, name)) }.map { |name| File.join(path, name) }
    end

    def scan(file)
      File.readlines(File.join(@root, file)).each_with_index.flat_map do |line, index|
        @sinks.filter_map { |pattern, sink, risk| ["#{file}:#{index + 1}", sink, risk] if line.match?(pattern) }
      end
    end
  end
end

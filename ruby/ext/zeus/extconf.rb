# frozen_string_literal: true

require "mkmf"

# Without a C compiler, with another Ruby, or where the extension does not compile,
# `zeus.rb` calls libraries with Fiddle.
found = begin
  RUBY_ENGINE == "ruby" && have_header("ruby/thread.h") &&
    checking_for("whether the extension compiles") { try_compile(File.read(File.join(__dir__, "native.c"))) }
rescue StandardError, SystemExit
  false
end
if found
  create_makefile("zeus/native")
else
  File.write("Makefile", dummy_makefile(".").join)
end

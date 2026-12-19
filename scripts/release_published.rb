# frozen_string_literal: true

require "json"

# gh api --paginate --slurp returns one array per page.
def release_published?(pages, tag)
  pages.any? do |page|
    page.any? { |release| release.fetch("tag_name") == tag && release.fetch("draft") == false }
  end
end

puts release_published?(JSON.parse($stdin.read), ARGV.fetch(0)) if $PROGRAM_NAME == __FILE__

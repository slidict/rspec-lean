# frozen_string_literal: true

require "json"

# gh api --paginate --slurp returns one array per page.
def release_published?(pages, tag)
  pages.any? do |page|
    page.any? { |release| release.fetch("tag_name") == tag && release.fetch("draft") == false }
  end
end

def first_baseline(pages, refs, sha, tag)
  return if rspec_release?(pages)

  release_tags(refs).reject { |name, target| target == sha || (tag && version(name) >= version(tag)) }
                    .keys.max_by { |name| version(name) }
end

def rspec_release?(pages)
  pages.flatten.any? { |release| !release.fetch("draft") && release.fetch("tag_name").start_with?("v") }
end

def release_tags(refs)
  # ls-remote lists the peeled commit after each annotated tag.
  tags = {}
  refs.each_line do |line|
    target, ref = line.split
    name = ref.delete_prefix("refs/tags/").delete_suffix("^{}")
    tags[name] = target if name.match?(/\Av\d+\.\d+\.\d+\z/)
  end
  tags
end

def version(tag)
  Gem::Version.new(tag.delete_prefix("v"))
end

if $PROGRAM_NAME == __FILE__
  pages = JSON.parse($stdin.read)
  if ARGV.first == "--baseline"
    tag = ENV.fetch("TAG", nil)
    puts "published=#{release_published?(pages, tag)}" if tag
    puts "from=#{first_baseline(pages, File.read(ARGV.fetch(1)), ENV.fetch('GITHUB_SHA'), tag)}"
  else
    puts release_published?(pages, ARGV.fetch(0))
  end
end

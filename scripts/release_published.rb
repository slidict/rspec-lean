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
  !published_versions(pages).empty?
end

# Versions of published rspec-lean releases. Drafts and prereleases never set
# the comparison baseline.
def published_versions(pages)
  pages.flatten.select { |release| release.fetch("tag_name").match?(/\Av\d+\.\d+\.\d+\z/) }
       .reject { |release| release.fetch("draft") || release.fetch("prerelease") }
       .map { |release| version(release.fetch("tag_name")) }
end

# The baseline when publishing the notes for tag: the largest tag below it
# that has a published release, so that a rerun for an older version never
# compares with a newer release, and a tag whose release never happened (a
# half-published version) is skipped. Without any such release, as before the
# first GitHub Release, the largest tag below it.
def previous_tag(refs, tag, pages = [])
  below = release_tags(refs).keys.select { |name| version(name) < version(tag) }
  released = below.select { |name| release_published?(pages, name) }
  (released.empty? ? below : released).max_by { |name| version(name) }
end

# Whether tag is the newest rspec-lean tag, so its release may become Latest.
def latest_tag?(refs, tag)
  release_tags(refs).keys.all? { |name| version(name) <= version(tag) }
end

# A release is in progress when a tag is newer than every published release:
# the release job pushed it and its notes are not published yet. Before the
# first GitHub Release, older tags have no releases, so nothing is in progress.
def release_in_progress?(pages, refs)
  published = published_versions(pages).max
  return false unless published

  release_tags(refs).keys.any? { |name| version(name) > published }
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
    refs = File.read(ARGV.fetch(1))
    tag = ENV.fetch("TAG", nil)
    if tag
      puts "published=#{release_published?(pages, tag)}"
      puts "from=#{previous_tag(refs, tag, pages)}"
      puts "latest=#{latest_tag?(refs, tag)}"
    else
      puts "in_progress=#{release_in_progress?(pages, refs)}"
      puts "from=#{first_baseline(pages, refs, ENV.fetch('GITHUB_SHA'), nil)}"
    end
  else
    puts release_published?(pages, ARGV.fetch(0))
  end
end

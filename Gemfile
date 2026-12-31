source 'https://rubygems.org'

if ENV['PHOTOCOPIER_PATH']
  gem 'photocopier', path: ENV.fetch('PHOTOCOPIER_PATH')
else
  # v1.5.0.pre.1 + Active Support 8.1 (GHSA-8474-xrp6-wh69).
  # Switch back to a tag at the next Photocopier release.
  gem 'photocopier', git: 'https://github.com/annrie/photocopier.git',
                     ref: '77c23052accbaa57e6d072306e2d284d330cd2c5'
end

gemspec

# BlueSpice "Frontend-Cache" service

A Varnish server in front of `wiki-web`. It caches only responses that are the same for every user:

| Requests | Cached | TTL |
|---|---|---|
| ResourceLoader (`load.php`) | yes, except `user=` (the user's own JS/CSS) and `debug=` | as sent by ResourceLoader: 30 days for versioned URLs, 5 minutes for the startup module and stylesheet links, 60 seconds for errors. Plus 6 h "grace": an expired object is delivered while it is refreshed in the background. |
| Static files below `/skins/`, `/extensions/`, `/resources/` | yes | as sent by the web server (mostly 7 days), 1 hour if there is none |
| Everything else: page views, `api.php`, `rest.php`, uploads (`img_auth.php`, `/images/`) | no, passed through | – |

The TTLs of the backend are never overridden. Otherwise changes to the code, `MediaWiki:Common.css/js`,
Gadgets, FlexiSkin, i18n messages etc. would not reach the users for hours. Page HTML is not cached, as
it depends on the user and the permissions, and MediaWiki does not send purges to this cache.

Responses carry an `X-Cache` header (`HIT`, `MISS`, `PASS`). Requests with a `BYPASSCACHE` cookie are
always passed through. The access log (Apache format, with hit/miss) is written to the container log.

# Environment variables
- `BACKEND_HOST`: The hostname of the backend service (default: `wiki-web`)
- `BACKEND_PORT`: The port of the backend service (default: `9090`)
- `VARNISH_SIZE`: Size of the cache storage in memory (default of the Varnish image: `100M`)

The cache listens on port `6881`.

#  Usage
In a `docker-compose.yml` it must be wired like this:
```yaml
  frontendcache:
    image: bluespice/frontendcache:5
    environment:
      BACKEND_HOST: wiki-web
      BACKEND_PORT: 9090
      VARNISH_SIZE: 256M
      VIRTUAL_HOST: ${WIKI_HOST}
      VIRTUAL_PORT: 6881
      VIRTUAL_PATH: /
    tmpfs:
      - /var/lib/varnish/varnishd:exec
    depends_on:
      - wiki-web
```

Make sure to remove `VIRTUAL_HOST`, `VIRTUAL_PORT` and `VIRTUAL_PATH` from the `wiki-web` service!
Otherwise the proxy balances between the cache and `wiki-web`.

MediaWiki must trust the cache for `X-Forwarded-For` (`$wgCdnServersNoPurge`). The BlueSpice wiki image
trusts its own /24 network, or the addresses in `WIKI_PROXY`.

## How to release a new version

### Build a new version of the image
```sh
docker build --no-cache --pull -t bluespice/frontendcache:latest .
```

### Apply proper tags
HINT: We align the image tags with the version of BlueSpice that it is compatible with.

Example:
```sh
docker tag bluespice/frontendcache:latest bluespice/frontendcache:5
docker tag bluespice/frontendcache:latest bluespice/frontendcache:5.2
docker tag bluespice/frontendcache:latest bluespice/frontendcache:5.2.1
```

### Push the image to the registry
Example:
```sh
docker push bluespice/frontendcache:latest
docker push bluespice/frontendcache:5
docker push bluespice/frontendcache:5.2
docker push bluespice/frontendcache:5.2.1
```

## Testing
Install `trivy` and run `trivy image bluespice/frontendcache` to check for vulnerabilities.

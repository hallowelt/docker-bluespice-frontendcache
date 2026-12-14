vcl 4.1;

import std;

# BlueSpice "Frontend-Cache"
#
# Caches only responses that are identical for every user:
#   - ResourceLoader responses (`load.php`), honouring the Cache-Control headers that ResourceLoader
#     sends (versioned URLs: 30 days, startup module and stylesheet links: 5 minutes, errors and
#     version mismatches: 60 seconds). The TTLs are NOT overridden, otherwise changes to code,
#     MediaWiki:Common.css/js, Gadgets, FlexiSkin, i18n messages, ... would not reach the clients.
#     "Grace" lets Varnish answer with the expired copy while it refreshes it in the background, so
#     the 5 minute TTL does not cause slow requests.
#   - Static files of skins, extensions and core (`/skins/`, `/extensions/`, `/resources/`).
#
# Everything else (page views, `api.php`, `rest.php`, uploaded files, ...) is passed to the backend
# unchanged. Page HTML depends on the user, the session and permissions, and MediaWiki does not send
# purges to this cache ($wgUseCdn is off), so caching it would serve outdated or private content.

backend default {
	.host = "###BACKEND_HOST###";
	.port = "###BACKEND_PORT###";
	.first_byte_timeout = 120s;
	.connect_timeout = 30s;
	.between_bytes_timeout = 120s;
}

acl purge {
	"localhost";
	"127.0.0.1";
	"###BACKEND_HOST###";
}

sub vcl_recv {
	# Varnish adds the client address to X-Forwarded-For itself, do not add it twice.

	if (req.method == "PURGE") {
		if (!client.ip ~ purge) {
			return (synth(405, "Not allowed."));
		}
		return (purge);
	}

	if (req.method != "GET" && req.method != "HEAD") {
		return (pass);
	}

	# Explicit opt-out, e.g. for debugging
	if (req.http.Cookie ~ "BYPASSCACHE") {
		return (pass);
	}

	if (req.http.Authorization) {
		return (pass);
	}

	# Static files of skins, extensions and core. Uploaded files (`/images/`, `img_auth.php`,
	# WebserverFileStreaming) are NOT matched, as they are subject to permissions.
	if (req.url ~ "^[^?]*/(skins|extensions|resources)/[^?]*\.(css|js|map|gif|jpe?g|png|svg|webp|ico|woff2?|ttf|eot|otf)(\?.*)?$") {
		unset req.http.Cookie;
		set req.http.X-Frontendcache-Class = "static";
		call normalize;
		return (hash);
	}

	# ResourceLoader. Its responses do not depend on the session, except for the private
	# `user=` modules (the user's own JS/CSS) and debug mode, which must not be shared.
	if (req.url ~ "^[^?]*/load\.php(\?|$)") {
		if (req.url ~ "[?&](user|debug)=") {
			return (pass);
		}
		unset req.http.Cookie;
		set req.http.X-Frontendcache-Class = "resourceloader";
		call normalize;
		return (hash);
	}

	# Page views, API, REST, uploads, ...
	return (pass);
}

sub normalize {
	# Same set of parameters in a different order -> same object
	set req.url = std.querysort(req.url);

	# Reduce the number of variants
	if (req.http.Accept-Encoding) {
		if (req.http.Accept-Encoding ~ "gzip") {
			set req.http.Accept-Encoding = "gzip";
		} else {
			unset req.http.Accept-Encoding;
		}
	}
}

sub vcl_backend_response {
	# Never cache errors of the backend. "Hit-for-miss" for a short time, so that requests are not
	# queued behind each other.
	if (beresp.status >= 500) {
		set beresp.uncacheable = true;
		set beresp.ttl = 10s;
		return (deliver);
	}

	if (beresp.http.Set-Cookie
		|| beresp.http.Cache-Control ~ "(private|no-store|no-cache)"
		|| beresp.http.Vary == "*"
	) {
		set beresp.uncacheable = true;
		set beresp.ttl = 120s;
		return (deliver);
	}

	if (bereq.http.X-Frontendcache-Class == "static") {
		# nginx sends 7 days for most static files, but some (e.g. `.ico`) have no expiry at all
		if (beresp.ttl <= 0s) {
			set beresp.ttl = 1h;
		}
		set beresp.grace = 1h;
	} elseif (bereq.http.X-Frontendcache-Class == "resourceloader") {
		# The TTL comes from ResourceLoader (s-maxage) and is not changed.
		# Answer with the expired object while it is refreshed in the background. In normal
		# operation, this delays changes by the duration of one backend request, not by the grace
		# period. It also keeps the wiki usable while the backend is temporarily down.
		set beresp.grace = 6h;
		# Keep the object to be able to revalidate it with its ETag (`If-None-Match` -> 304)
		set beresp.keep = 1d;
	}

	return (deliver);
}

sub vcl_deliver {
	if (obj.uncacheable) {
		set resp.http.X-Cache = "PASS";
	} elseif (obj.hits > 0) {
		set resp.http.X-Cache = "HIT";
	} else {
		set resp.http.X-Cache = "MISS";
	}
	unset resp.http.Via;
	unset resp.http.X-Powered-By;
	unset resp.http.X-Varnish;
}

sub vcl_synth {
	set resp.http.X-Cache = "SYNTH";
}

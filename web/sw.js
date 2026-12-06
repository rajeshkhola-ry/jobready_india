// GRJ Service Worker v20261206a
// Offline-first caching for zero-latency WASM execution
//
// CACHE_NAME CHANGE (6 Dec 2026): any edit to this file makes browsers install
// the new worker, whose activate step deletes every other cache. Changing the
// name here is what clears out the stale app code that the previous worker
// had pinned (see the app-code rule in the fetch handler below).
const CACHE_NAME = 'grj-cache-v20261206a';

const PRECACHE_ASSETS = [
  '/',
  '/manifest.json',
  '/flutter_bootstrap.js',
  '/icons/GRJ-192.png',
  '/icons/GRJ-512.png',
  '/icons/GRJ-maskable-192.png',
  '/icons/GRJ-maskable-512.png',
  '/icons/logo-gold.svg',
];

// Cache on install
self.addEventListener('install', function (event) {
  event.waitUntil(
    caches.open(CACHE_NAME).then(function (cache) {
      return cache.addAll(PRECACHE_ASSETS).catch(function () {});
    }).then(function () {
      return self.skipWaiting();
    })
  );
});

// Remove old caches on activate
self.addEventListener('activate', function (event) {
  event.waitUntil(
    caches.keys().then(function (cacheNames) {
      return Promise.all(
        cacheNames.map(function (name) {
          if (name !== CACHE_NAME) {
            return caches.delete(name);
          }
        })
      );
    }).then(function () {
      return self.clients.claim();
    }).then(function () {
      // Announce our own version to every open tab so the client can reload
      // exactly once per real deployment (see web/index.html's reloadForNewVersion).
      return self.clients.matchAll({ includeUncontrolled: true }).then(function (clients) {
        clients.forEach(function (client) {
          client.postMessage({ type: 'GRJ_SW_ACTIVATED', version: CACHE_NAME });
        });
      });
    })
  );
});

// Allow the page to explicitly request this worker skip the waiting phase
// (sent from web/index.html's registerServiceWorker on updatefound/waiting).
self.addEventListener('message', function (event) {
  var data = event && event.data;
  if (data && (data.action === 'skipWaiting' || data.type === 'SKIP_WAITING')) {
    self.skipWaiting();
  }
});

self.addEventListener('fetch', function (event) {
  var request = event.request;

  // Only handle GET; skip non-same-origin
  if (request.method !== 'GET') return;
  try {
    var reqUrl = new URL(request.url);
    if (reqUrl.origin !== self.location.origin) return;
    // Skip API calls and dynamic routes
    if (reqUrl.pathname.startsWith('/api/')) return;
  } catch (_) { return; }

  // Navigation (HTML): network-first so updates propagate immediately
  if (request.mode === 'navigate') {
    event.respondWith(
      fetch(request).catch(function () {
        return caches.match('/').then(function (cached) {
          return cached || caches.match(request);
        });
      })
    );
    return;
  }

  // App code: never from this cache. main.dart.js, its main.dart.js_N.part.js
  // chunks, flutter.js and flutter_bootstrap.js keep the same names in every
  // build, so cache-first served a returning visitor the first copy it ever
  // fetched, indefinitely, whatever had been deployed since. On 6 Dec 2026
  // that kept the pre-fix router running on getreadyjob.com (deep links
  // rewritten to "/") while a fresh host showed the fixed build. These go to
  // the network with cache: 'no-cache', which makes the browser revalidate
  // by ETag (a 304 when nothing changed) even if its HTTP cache still holds a
  // copy from before firebase.json sent no-cache for them - the .part.js
  // chunks carry no ?v= of their own.
  if (/\/(main\.dart\.js[^/]*|flutter\.js|flutter_bootstrap\.js)$/.test(reqUrl.pathname)) {
    event.respondWith(fetch(new Request(request, { cache: 'no-cache' })));
    return;
  }

  // WASM / JS / fonts / images: cache-first for zero-latency re-loads
  var url = request.url;
  if (/\.(wasm|js|dart\.js|ttf|woff2?|png|svg|ico|gif|jpg|jpeg|css)(\?|$)/.test(url)) {
    event.respondWith(
      caches.match(request).then(function (cached) {
        if (cached) return cached;
        return fetch(request).then(function (response) {
          if (response && response.status === 200) {
            var clone = response.clone();
            caches.open(CACHE_NAME).then(function (cache) {
              cache.put(request, clone);
            });
          }
          return response;
        }).catch(function () { return cached; });
      })
    );
    return;
  }

  // Everything else: network only
});

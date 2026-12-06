import 'dart:convert';

import 'package:universal_html/html.dart' as html;

/// Shared helper for setting per-page SEO metadata on web builds: tab title,
/// meta description/keywords, OG/Twitter tags, canonical + hreflang links,
/// and optional JSON-LD structured data.
///
/// Consolidates the pattern that used to be copy-pasted privately inside
/// blog_page.dart, blog_detail_page.dart, and convert_tool_page.dart.
class SeoHelper {
  const SeoHelper._();

  static const String baseUrl = 'https://getreadyjob.com';

  /// The one form of a site path that the site serves with a 200: every page
  /// except the root ends in '/'. scripts/prerender.js writes each public page
  /// as <route>/index.html, so Firebase Hosting 301s '/merge' to '/merge/'; a
  /// canonical, sitemap entry or internal link without the slash points at a
  /// redirect. canonicalPath('/merge') and canonicalPath('/merge/') are both
  /// '/merge/'; canonicalPath('/') is '/'.
  static String canonicalPath(String path) {
    var trimmed = path;
    while (trimmed.length > 1 && trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.isEmpty || trimmed == '/') {
      return '/';
    }
    return '$trimmed/';
  }

  /// Absolute canonical URL for a site path, in the served form (see
  /// [canonicalPath]).
  static String canonicalUrl(String path) => '$baseUrl${canonicalPath(path)}';

  /// Applies title/meta/canonical/OG/Twitter tags for the current page.
  /// [path] is the site-relative route (e.g. '/govt-verifier') used to build
  /// the canonical and hreflang URLs. Pass [jsonLd] to also upsert a
  /// structured-data script tag, keyed by [jsonLdKey] (defaults to [path]).
  static void apply({
    required String title,
    required String description,
    required String path,
    String? keywords,
    Map<String, dynamic>? jsonLd,
    String? jsonLdKey,
  }) {
    final url = path.startsWith('http') ? path : canonicalUrl(path);

    html.document.title = title;
    upsertMetaTag(name: 'description', content: description);
    if (keywords != null) {
      upsertMetaTag(name: 'keywords', content: keywords);
    }
    upsertMetaTag(name: 'geo.region', content: 'IN');
    upsertMetaTag(property: 'og:title', content: title);
    upsertMetaTag(property: 'og:description', content: description);
    upsertMetaTag(property: 'og:url', content: url);
    upsertMetaTag(name: 'twitter:title', content: title);
    upsertMetaTag(name: 'twitter:description', content: description);
    upsertLinkTag(rel: 'canonical', href: url);
    upsertLinkTag(rel: 'alternate', href: url, hreflang: 'x-default');
    upsertLinkTag(rel: 'alternate', href: url, hreflang: 'en-in');

    if (jsonLd != null) {
      upsertJsonLdScript(json: jsonLd, key: jsonLdKey ?? path);
    }

    _syncStaticSeoDiv(title: title, description: description, path: path);
  }

  /// The `#grj-seo-static` div in web/index.html is a hidden, hardcoded
  /// homepage snapshot meant as a crawler fallback for when Flutter's own
  /// canvas-rendered content isn't picked up. It never updates on its own,
  /// so every tool page was serving identical homepage text in its
  /// indexable DOM. This mirrors it to the current page's real title/
  /// description whenever [apply] runs, instead of leaving it frozen.
  ///
  /// Except on the page scripts/prerender.js wrote that copy for: there the
  /// div already holds the page's full text (headings, how-to, FAQ), and
  /// replacing it with a one-line title would throw away exactly what the
  /// page is meant to rank on. After in-app navigation to another route the
  /// copy no longer belongs, so it is replaced as before.
  static void _syncStaticSeoDiv({
    required String title,
    required String description,
    required String path,
  }) {
    final container = html.document.getElementById('grj-seo-static');
    if (container == null) {
      return;
    }
    final prerenderedFor = container.getAttribute('data-grj-route');
    if (prerenderedFor != null && !path.startsWith('http') && prerenderedFor == canonicalPath(path)) {
      return;
    }
    container.attributes.remove('data-grj-prerendered');
    container.attributes.remove('data-grj-route');
    container.children.clear();
    final header = html.document.createElement('header');
    header.append(html.document.createElement('h1')..text = title);
    header.append(html.document.createElement('p')..text = description);
    container.append(header);
  }

  static void upsertMetaTag({String? name, String? property, required String content}) {
    final selector = name != null
        ? 'meta[name="$name"]'
        : 'meta[property="$property"]';
    final existing = html.document.querySelector(selector);
    if (existing != null) {
      existing.setAttribute('content', content);
      return;
    }

    final meta = html.MetaElement();
    if (name != null) {
      meta.setAttribute('name', name);
    }
    if (property != null) {
      meta.setAttribute('property', property);
    }
    meta.setAttribute('content', content);
    html.document.head!.append(meta);
  }

  static void upsertLinkTag({required String rel, required String href, String? hreflang}) {
    final selector = hreflang != null
        ? 'link[rel="$rel"][hreflang="$hreflang"]'
        : 'link[rel="$rel"]';
    final existing = html.document.querySelector(selector);
    if (existing != null) {
      existing.setAttribute('href', href);
      return;
    }

    final link = html.LinkElement()
      ..setAttribute('rel', rel)
      ..setAttribute('href', href);
    if (hreflang != null) {
      link.setAttribute('hreflang', hreflang);
    }
    html.document.head!.append(link);
  }

  static void upsertJsonLdScript({required Map<String, dynamic> json, required String key}) {
    final existing = html.document.querySelector('script[data-seo-page="$key"]');
    existing?.remove();

    final script = html.ScriptElement();
    script.type = 'application/ld+json';
    script.setAttribute('data-seo-page', key);
    script.text = jsonEncode(json);
    html.document.head!.append(script);
  }
}

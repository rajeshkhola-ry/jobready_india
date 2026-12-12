import 'package:flutter/material.dart';

import '../Services/api_config.dart';
import '../Services/public_brand_config.dart';
import '../Utils/web_safe_browser.dart';

class ProductionFooter extends StatelessWidget {
  final bool compact;

  const ProductionFooter({
    super.key,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 860;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 16 : 22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0E233A), Color(0xFF102942)],
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'GETREADYJOB',
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 18 : 22,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Professional tools for resumes, documents, PDF workflows, and productivity tasks.',
            style: TextStyle(
              color: Color(0xFFCBD5E1),
              fontSize: 13,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _FooterRouteLink(label: 'About Us', route: '/about'),
              _FooterRouteLink(label: 'Contact', route: '/contact'),
              _FooterRouteLink(label: 'Pricing', route: '/pricing'),
              _FooterRouteLink(label: 'AI Mock Interview', route: '/ai-mock-interview'),
              _FooterRouteLink(label: 'FAQ', route: '/faq'),
              _FooterRouteLink(label: 'Help Center / Support', route: '/support'),
              _FooterManualLink(label: 'Manual', url: '/manual.html'),
              _FooterRouteLink(label: 'Privacy Policy', route: '/privacy'),
              _FooterRouteLink(label: 'Terms & Conditions', route: '/terms'),
              _FooterRouteLink(label: 'Cookie Policy', route: '/cookie-policy'),
              _FooterRouteLink(label: 'Disclaimer', route: '/disclaimer'),
              _FooterRouteLink(label: 'Customer Reviews / Testimonials', route: '/testimonials'),
              _FooterRouteLink(label: 'Admin Login', route: '/admin'),
            ],
          ),
          const SizedBox(height: 16),
          isWide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Expanded(child: _BusinessAndSocialBlock()),
                    SizedBox(width: 12),
                    Expanded(child: _FooterMetaBlock()),
                  ],
                )
              : const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _BusinessAndSocialBlock(),
                    SizedBox(height: 12),
                    _FooterMetaBlock(),
                  ],
                ),
        ],
      ),
    );
  }
}

class _FooterRouteLink extends StatelessWidget {
  final String label;
  final String route;

  const _FooterRouteLink({
    required this.label,
    required this.route,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => Navigator.pushNamed(context, route),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0x1FFFFFFF),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: const Color(0xFF36506B)),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _FooterManualLink extends StatelessWidget {
  final String label;
  final String url;
  const _FooterManualLink({
    required this.label,
    required this.url,
  });
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => WebSafeBrowser.openWindow(url),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0x1FFFFFFF),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: const Color(0xFF36506B)),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

class _BusinessAndSocialBlock extends StatelessWidget {
  const _BusinessAndSocialBlock();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Business email: ${PublicBrandConfig.supportEmail}',
          style: const TextStyle(
            color: Color(0xFFCBD5E1),
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text(
              'Social: ',
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 12,
                height: 1.5,
              ),
            ),
            _FooterSocialLink(label: 'LinkedIn', url: ApiConfig.socialLinks['linkedin']!),
            const Text(' • ', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
            _FooterSocialLink(label: 'Facebook', url: ApiConfig.socialLinks['facebook']!),
            const Text(' • ', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
            _FooterSocialLink(label: 'Instagram', url: ApiConfig.socialLinks['instagram']!),
          ],
        ),
        const SizedBox(height: 8),
        const Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'More from Druta Systems: ',
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 12,
                height: 1.5,
              ),
            ),
            _FooterSocialLink(
              label: 'TheClipEditor - free online video editor',
              url: 'https://www.theclipeditor.com/',
            ),
          ],
        ),
      ],
    );
  }
}

class _FooterSocialLink extends StatelessWidget {
  final String label;
  final String url;

  const _FooterSocialLink({required this.label, required this.url});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => WebSafeBrowser.openWindow(url),
      child: Text(
        label,
        style: const TextStyle(
          color: Color(0xFFBFDBFE),
          fontSize: 12,
          fontWeight: FontWeight.w700,
          decoration: TextDecoration.underline,
        ),
      ),
    );
  }
}

class _FooterMetaBlock extends StatelessWidget {
  const _FooterMetaBlock();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Website: getreadyjob.com',
          style: TextStyle(
            color: Color(0xFF94A3B8),
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Patent Pending (Indian Patent App No. 202611096315) • Copyright 2026 GETREADYJOB. All rights reserved.',
          style: TextStyle(
            color: Color(0xFFCBD5E1),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text(
              'This site is designed, developed & technically supported by ',
              style: TextStyle(
                color: Color(0xFFCBD5E1),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            InkWell(
              onTap: () => WebSafeBrowser.openWindow('https://www.drutasystems.com'),
              child: const Text(
                'www.drutasystems.com',
                style: TextStyle(
                  color: Color(0xFFCBD5E1),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

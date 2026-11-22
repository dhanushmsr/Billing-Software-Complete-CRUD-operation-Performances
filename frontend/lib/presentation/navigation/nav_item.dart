import 'package:flutter/material.dart';

class NavGroup {
  final String title;
  final List<NavItem> items;

  const NavGroup({required this.title, required this.items});
}

class NavItem {
  final String id;
  final String label;
  final IconData icon;
  final IconData? activeIcon;
  final String? badge;
  final Color? badgeColor;
  final List<String>? requiredPermissions;

  const NavItem({
    required this.id,
    required this.label,
    required this.icon,
    this.activeIcon,
    this.badge,
    this.badgeColor,
    this.requiredPermissions,
  });
}

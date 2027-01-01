import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class EnterpriseTopbar extends StatelessWidget {
  final String pageTitle;
  final List<String> breadcrumbs;
  final VoidCallback onToggleSidebar;
  final VoidCallback onSearchTriggered;
  final Widget? quickAction;
  final String modeLabel;
  final bool isOnline;
  final VoidCallback? onBack;

  const EnterpriseTopbar({
    super.key,
    required this.pageTitle,
    required this.breadcrumbs,
    required this.onToggleSidebar,
    required this.onSearchTriggered,
    this.quickAction,
    required this.modeLabel,
    required this.isOnline,
    this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 960;
        final isCompactBadge = constraints.maxWidth < 860;
        final isMobile = constraints.maxWidth < 680;
        final showBreadcrumbs = constraints.maxWidth >= 1150 && breadcrumbs.isNotEmpty;

        return ClipRect(
          child: Container(
            height: 64,
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 8 : 16),
            decoration: const BoxDecoration(
              color: Color(0xFF0D0D10),
              border: Border(bottom: BorderSide(color: AppColors.slate200, width: 1)),
            ),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.menu_rounded, size: 20, color: AppColors.slate700),
                  tooltip: 'Toggle Navigation',
                  onPressed: onToggleSidebar,
                ),
                if (onBack != null) ...[
                  const SizedBox(width: 2),
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded, size: 20, color: AppColors.slate800),
                    tooltip: 'Go Back',
                    onPressed: onBack,
                  ),
                ],
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showBreadcrumbs)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (int i = 0; i < breadcrumbs.length; i++) ...[
                                  Text(
                                    breadcrumbs[i],
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: i == breadcrumbs.length - 1 ? FontWeight.w600 : FontWeight.w400,
                                      color: i == breadcrumbs.length - 1 ? AppColors.slate700 : AppColors.slate400,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    softWrap: false,
                                  ),
                                  if (i < breadcrumbs.length - 1)
                                    const Padding(
                                      padding: EdgeInsets.symmetric(horizontal: 4),
                                      child: Icon(Icons.chevron_right_rounded, size: 12, color: AppColors.slate400),
                                    ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      Text(
                        pageTitle,
                        style: TextStyle(
                          fontSize: isMobile ? 14 : 15,
                          fontWeight: FontWeight.w800,
                          color: AppColors.slate900,
                        ),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),

                // Search Control
                if (!isDesktop)
                  IconButton(
                    icon: const Icon(Icons.search_rounded, size: 20, color: AppColors.slate600),
                    tooltip: 'Search...',
                    onPressed: onSearchTriggered,
                  )
                else
                  InkWell(
                    onTap: onSearchTriggered,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: AppColors.slate100,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.slate200),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.search_rounded, size: 16, color: AppColors.slate500),
                          SizedBox(width: 8),
                          Text(
                            'Search...',
                            style: TextStyle(fontSize: 12, color: AppColors.slate500),
                          ),
                          SizedBox(width: 16),
                          Text(
                            '⌘K',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: AppColors.slate400,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Mode Badge: icon-only below 860px, full pill on wide desktop
                const SizedBox(width: 6),
                if (isCompactBadge)
                  Tooltip(
                    message: modeLabel,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: isOnline ? AppColors.primaryLight : AppColors.successLight,
                        shape: BoxShape.circle,
                        border: Border.all(color: isOnline ? AppColors.primaryBorder : AppColors.successBorder),
                      ),
                      child: Icon(
                        isOnline ? Icons.cloud_done_rounded : Icons.wifi_off_rounded,
                        size: 14,
                        color: isOnline ? AppColors.primary : AppColors.success,
                      ),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: isOnline ? AppColors.primaryLight : AppColors.successLight,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: isOnline ? AppColors.primaryBorder : AppColors.successBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isOnline ? Icons.cloud_done_rounded : Icons.wifi_off_rounded,
                          size: 13,
                          color: isOnline ? AppColors.primary : AppColors.success,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          modeLabel,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: isOnline ? AppColors.primary : AppColors.success,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ],
                    ),
                  ),

                if (quickAction != null) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    flex: 0,
                    child: quickAction!,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

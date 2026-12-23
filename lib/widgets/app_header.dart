import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Chat header: menu button, title and a status line (dot + words).
class AppHeader extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final String status;
  final bool ready;
  final VoidCallback onMenu;
  final VoidCallback onMore;

  const AppHeader({
    super.key,
    required this.title,
    required this.status,
    required this.ready,
    required this.onMenu,
    required this.onMore,
  });

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<AppTokens>() ?? AppTokens.graphite;
    return AppBar(
      toolbarHeight: 64,
      backgroundColor: tokens.bg,
      elevation: 0,
      centerTitle: true,
      leading: IconButton(
        icon: const Icon(Icons.menu_rounded),
        tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
        onPressed: onMenu,
      ),
      title: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: tokens.text,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: ready ? tokens.ok : tokens.warn,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: tokens.textMuted, fontSize: 12),
                ),
              ),
            ],
          ),
        ],
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.more_vert_rounded),
          tooltip: MaterialLocalizations.of(context).showMenuTooltip,
          onPressed: onMore,
        ),
      ],
    );
  }
}

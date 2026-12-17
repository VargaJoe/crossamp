// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'package:contextual_menu/contextual_menu.dart' as menus;
import 'package:flutter/material.dart';
import '../feature_chrome.dart';

/// The same command tree used by the native player menu, with phone-sized
/// navigation and scrollable submenus. Commands are selected after the route
/// closes so file pickers and dialogs use the player's live context.
class MobilePlayerMenu extends StatefulWidget {
  const MobilePlayerMenu(
      {super.key, required this.menu, this.title = 'Player menu'});
  final menus.Menu menu;
  final String title;

  @override
  State<MobilePlayerMenu> createState() => _MobilePlayerMenuState();
}

class _MobilePlayerMenuState extends State<MobilePlayerMenu> {
  final _path = <menus.MenuItem>[];

  void _back() {
    if (_path.isEmpty) {
      Navigator.of(context).pop();
    } else {
      setState(() => _path.removeLast());
    }
  }

  @override
  Widget build(BuildContext context) {
    final menu = _path.isEmpty ? widget.menu : _path.last.submenu!;
    return PopScope(
        canPop: _path.isEmpty,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: CrossAmpPage(
            automaticallyImplyLeading: false,
            title: _path.isEmpty ? widget.title : _path.last.label!,
            body: SafeArea(
                child: ListView(children: [
              for (final item in menu.items ?? <menus.MenuItem>[])
                if (item.type == 'separator')
                  const Divider()
                else
                  ListTile(
                      enabled: !item.disabled,
                      leading: item.type == 'checkbox'
                          ? Icon(item.checked == true
                              ? Icons.check_box
                              : Icons.check_box_outline_blank)
                          : null,
                      title: Text(item.label ?? ''),
                      subtitle:
                          item.toolTip == null ? null : Text(item.toolTip!),
                      trailing: item.submenu == null
                          ? null
                          : const Icon(Icons.chevron_right),
                      onTap: () {
                        if (item.submenu != null) {
                          setState(() => _path.add(item));
                        } else {
                          Navigator.of(context).pop(item);
                        }
                      }),
            ]))));
  }
}

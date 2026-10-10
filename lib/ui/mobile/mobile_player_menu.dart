import 'package:contextual_menu/contextual_menu.dart' as menus;
import 'package:flutter/material.dart';

/// The same command tree used by the native player menu, with phone-sized
/// navigation and scrollable submenus. Commands are selected after the route
/// closes so file pickers and dialogs use the player's live context.
class MobilePlayerMenu extends StatefulWidget {
  const MobilePlayerMenu({super.key, required this.menu});
  final menus.Menu menu;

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
        child: Scaffold(
            appBar: AppBar(
                leading: IconButton(
                    tooltip: 'Back',
                    onPressed: _back,
                    icon: const Icon(Icons.arrow_back)),
                title: Text(_path.isEmpty ? 'Player menu' : _path.last.label!)),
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

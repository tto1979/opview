// navigation (TOP): the destination from a Google / Apple Maps link, coordinates or a name, favorites and recent
// places, the Mapbox token (without comma prime), the traffic ahead on Taiwan's freeways with its TDX key, and the offline map, on
// the device's /api/nav (its /nav page's API)

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/ui/freeway_reminders.dart';

class NavView extends StatefulWidget {
  final DeviceApi api;
  final VoidCallback onUnpaired;

  const NavView({super.key, required this.api, required this.onUnpaired});

  @override
  State<NavView> createState() => _NavViewState();
}

/// a refusal from the device in the phone's language
String navErrorText(ApiException e) => e.status == 0 ? T.networkError : (T.navError(e.code) ?? e.message);

class _NavViewState extends State<NavView> {
  final _query = TextEditingController();
  NavStatus? _status;
  String? _error;
  bool _missing = false; // 404: a TOP version without navigation
  List<NavPlace>? _results;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final status = await widget.api.navStatus();
      if (!mounted) return;
      setState(() {
        _status = status;
        _error = null;
        _missing = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.unpaired) {
        widget.onUnpaired();
        return;
      }
      setState(() {
        _missing = e.status == 404;
        _error = navErrorText(e);
      });
    }
  }

  /// what came of it, instead of the last one's: long enough to read
  void _snack(String text) => ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text), duration: Duration(seconds: text.length > 40 ? 12 : 4)));

  /// one change on the device (one at a time), what to tell about it, then the device's state again
  Future<void> _run(Future<String?> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final done = await action();
      if (done != null && mounted) _snack(done);
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.unpaired) {
        widget.onUnpaired();
        return;
      }
      _snack(navErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.isEmpty || _busy) return;
    FocusScope.of(context).unfocus();
    await _run(() async {
      final results = await widget.api.navSearch(query);
      if (mounted) setState(() => _results = results);
      return results.isEmpty ? T.navNoResults : null;
    });
  }

  /// a link copied from Google Maps' or Apple Maps' share button
  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    _query.text = text;
    await _search();
  }

  Future<void> _go(NavPlace place) => _run(() async {
        final saved = await widget.api.setNavDestination(place);
        if (mounted) {
          setState(() => _results = null);
          _query.clear();
        }
        return T.navDestinationSet(saved.title);
      });

  Future<void> _favorite(NavPlace place, bool favorite) => _run(() async {
        await widget.api.setNavFavorite(place, favorite);
        return null;
      });

  Future<void> _clear() => _run(() async {
        await widget.api.clearNavDestination();
        return null;
      });

  Future<void> _setEnabled(bool enabled) => _run(() async {
        await widget.api.setParam('NavigationEnabled', enabled);
        return null;
      });

  Future<void> _editToken(NavStatus status) async {
    final token = await showNavTokenDialog(context, status);
    if (token == null) return;
    await _run(() async {
      final saved = await widget.api.setNavToken(token);
      if (token.isEmpty) return T.navTokenRemoved;
      return saved.verified == null ? T.navTokenUnverified : T.navTokenSaved;
    });
  }

  Future<void> _setFreeway(bool enabled) => _run(() async {
        await widget.api.setFreewayTraffic(enabled);
        return null;
      });

  Future<void> _editTdxKey(NavStatus status) async {
    final key = await showTdxKeyDialog(context, status);
    if (key == null) return;
    await _run(() async {
      final verified = await widget.api.setTdxKey(key.id, key.secret);
      if (key.id.isEmpty) return T.navTokenRemoved;
      return verified == null ? T.tdxUnverified : T.navTokenSaved;
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    if (status == null) {
      if (_error == null) return const Center(child: CircularProgressIndicator());
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_missing ? T.navNeedsUpdate : T.loadFailed(_error!), textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  setState(() => _error = null);
                  _load();
                },
                child: Text(T.retry),
              ),
            ],
          ),
        ),
      );
    }
    final theme = Theme.of(context);
    final destination = status.destination;
    final results = _results;
    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              SwitchListTile(
                title: Text(T.navEnabled),
                subtitle: Text(T.navEnabledHint),
                value: status.enabled,
                onChanged: _busy ? null : _setEnabled,
              ),
              _header(T.navDestination),
              ListTile(
                leading: Icon(Icons.flag, color: destination == null ? null : theme.colorScheme.primary),
                title: Text(destination?.title ?? T.navNoDestination),
                subtitle: destination == null || destination.name.isEmpty ? null : Text(destination.coordinates),
                trailing: destination == null
                    ? null
                    : IconButton(icon: const Icon(Icons.close), tooltip: T.navClear, onPressed: _busy ? null : _clear),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _query,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: T.navSearchHint,
                        border: const OutlineInputBorder(),
                        isDense: true,
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.content_paste),
                          tooltip: T.navPaste,
                          onPressed: _busy ? null : _paste,
                        ),
                      ),
                      onSubmitted: (_) => _search(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _busy ? null : _search,
                    icon: const Icon(Icons.search),
                    label: Text(T.search),
                  ),
                ],
              ),
              if (!status.hasToken)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                  child: Text(T.navError('needs_token')!, style: theme.textTheme.bodySmall),
                ),
              if (results != null) ...[
                for (final place in results) _place(status, place),
              ],
              if (status.favorites.isNotEmpty) ...[
                _header(T.navFavorites),
                for (final place in status.favorites) _place(status, place),
              ],
              if (status.recent.isNotEmpty) ...[
                _header(T.navRecent),
                for (final place in status.recent) _place(status, place),
              ],
              _header(T.navToken),
              ListTile(
                leading: const Icon(Icons.key),
                title: Text(status.hasToken ? status.token : T.navNoToken),
                subtitle: Text(T.navTokenHint),
                trailing: TextButton(onPressed: _busy ? null : () => _editToken(status), child: Text(T.navSetToken)),
              ),
              if (status.freewayAvailable) ...[
                _header(T.freewayTraffic),
                SwitchListTile(
                  title: Text(T.freewayEnabled),
                  subtitle: Text(T.freewayHint),
                  value: status.freewayEnabled,
                  onChanged: _busy ? null : _setFreeway,
                ),
                if (status.freewayEnabled) ...[
                  ListTile(
                    leading: const Icon(Icons.key),
                    title: Text(status.hasTdxKey ? T.tdxSet : T.tdxNone),
                    subtitle: Text(T.tdxHint),
                    trailing: TextButton(onPressed: _busy ? null : () => _editTdxKey(status), child: Text(T.navSetToken)),
                  ),
                  const FreewayReminders(),
                ],
              ],
              _header(T.navOfflineMap),
              ListTile(
                leading: Icon(status.offlineMap || status.mapdMap ? Icons.map : Icons.map_outlined),
                title: Text(status.offlineMap
                    ? T.navOfflinePresent(formatBytes(status.offlineMapSize))
                    : (status.mapdMap ? T.navOfflineMapd : T.navOfflineMissing)),
              ),
            ],
          ),
        ),
        if (_busy) const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator()),
      ],
    );
  }

  Widget _header(String text) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(text, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
    );
  }

  /// tap: navigate there; the star: a favorite or not
  Widget _place(NavStatus status, NavPlace place) {
    final favorite = status.isFavorite(place);
    final current = status.destination?.samePlace(place) ?? false;
    final detail = place.address.isNotEmpty && place.address != place.name ? place.address : place.coordinates;
    return ListTile(
      leading: Icon(current ? Icons.flag : Icons.place_outlined),
      title: Text(place.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: _busy ? null : () => _go(place),
      trailing: IconButton(
        icon: Icon(favorite ? Icons.star : Icons.star_border),
        tooltip: favorite ? T.navRemoveFavorite : T.navAddFavorite,
        onPressed: _busy ? null : () => _favorite(place, !favorite),
      ),
    );
  }
}

/// the token to save, '' to remove it, null for nothing
Future<String?> showNavTokenDialog(BuildContext context, NavStatus status) {
  final controller = TextEditingController();
  String? typed() => controller.text.trim().isEmpty ? null : controller.text.trim();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(T.navToken),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(T.navTokenHint),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(hintText: status.hasToken ? status.token : 'pk.…', border: const OutlineInputBorder()),
            onSubmitted: (_) => Navigator.pop(context, typed()),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(T.cancel)),
        if (status.hasToken) TextButton(onPressed: () => Navigator.pop(context, ''), child: Text(T.navRemoveToken)),
        FilledButton(onPressed: () => Navigator.pop(context, typed()), child: Text(T.navSave)),
      ],
    ),
  );
}

/// the key to save, both '' to remove it, null for nothing
Future<({String id, String secret})?> showTdxKeyDialog(BuildContext context, NavStatus status) =>
    showDialog<({String id, String secret})>(context: context, builder: (context) => _TdxKeyDialog(hasKey: status.hasTdxKey));

class _TdxKeyDialog extends StatefulWidget {
  final bool hasKey;

  const _TdxKeyDialog({required this.hasKey});

  @override
  State<_TdxKeyDialog> createState() => _TdxKeyDialogState();
}

class _TdxKeyDialogState extends State<_TdxKeyDialog> {
  final _id = TextEditingController();
  final _secret = TextEditingController();

  @override
  void initState() {
    super.initState();
    _id.addListener(_changed);
    _secret.addListener(_changed);
  }

  @override
  void dispose() {
    _id.dispose();
    _secret.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  bool get _whole => _id.text.trim().isNotEmpty && _secret.text.trim().isNotEmpty;

  void _save() {
    if (_whole) Navigator.pop(context, (id: _id.text.trim(), secret: _secret.text.trim()));
  }

  Widget _field(TextEditingController controller, String label, {bool last = false}) => TextField(
        controller: controller,
        autofocus: !last,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: last ? TextInputAction.done : TextInputAction.next,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        onSubmitted: last ? (_) => _save() : null,
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: Text(T.tdxTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(T.tdxHint),
            const SizedBox(height: 12),
            _field(_id, 'Client Id'),
            const SizedBox(height: 12),
            _field(_secret, 'Client Secret', last: true),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(T.cancel)),
          if (widget.hasKey) TextButton(onPressed: () => Navigator.pop(context, (id: '', secret: '')), child: Text(T.navRemoveToken)),
          FilledButton(onPressed: _whole ? _save : null, child: Text(T.navSave)),
        ],
      );
}

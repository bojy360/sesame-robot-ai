import 'package:flutter/material.dart';

import '../ui/ui.dart';
import 'paint_cart.dart';
import 'paint_scheme.dart';
import 'part_thumbnails.dart';

/// The recolored parts waiting to be bought, each pictured as its 3D part
/// in its paint, with the total and 结算 (the shop is not open yet).
class CartPage extends StatefulWidget {
  const CartPage({super.key});

  @override
  State<CartPage> createState() => _CartPageState();
}

class _CartPageState extends State<CartPage> {
  final _cart = PaintCart.shared;

  @override
  void initState() {
    super.initState();
    _cart.load();
  }

  Future<void> _clear() async {
    final ok = await confirmAction(
      context,
      title: '清空购物车',
      confirm: '清空',
      destructive: true,
    );
    if (ok) await _cart.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<List<CartItem>>(
      valueListenable: _cart,
      builder: (context, items, _) => Scaffold(
        appBar: AppBar(
          title: const Text('购物车'),
          actions: [
            IconButton(
              tooltip: '清空购物车',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: items.isEmpty ? null : _clear,
            ),
          ],
        ),
        body: items.isEmpty
            ? const EmptyState(
                icon: Icons.shopping_cart_outlined,
                text: '购物车是空的',
              )
            : Stack(
                children: [
                  ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) => _CartTile(
                      item: items[index],
                      onCount: (count) => _cart.setCount(index, count),
                    ),
                  ),
                  PartThumbnailRenderer(
                    items: [for (final item in items) (item.part, item.paint)],
                  ),
                ],
              ),
        bottomNavigationBar: Container(
          color: theme.colorScheme.surfaceContainer,
          padding: EdgeInsets.fromLTRB(
            Spacing.lg,
            Spacing.md,
            Spacing.lg,
            Spacing.md + MediaQuery.paddingOf(context).bottom,
          ),
          child: Row(
            children: [
              Text('合计', style: theme.textTheme.bodyMedium),
              const SizedBox(width: Spacing.sm),
              Text(
                formatPrice(_cart.total),
                style: theme.textTheme.titleLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
              const Spacer(),
              FilledButton(
                onPressed: items.isEmpty
                    ? null
                    : () => showToast(context, '商城规划中'),
                child: Text('结算（${_cart.pieces}）'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CartTile extends StatelessWidget {
  const _CartTile({required this.item, required this.onCount});

  final CartItem item;
  final ValueChanged<int> onCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      leading: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(Radii.sm),
        ),
        child: ListenableBuilder(
          listenable: PartThumbnails.shared,
          builder: (context, _) {
            final png = PartThumbnails.shared.of(item.part, item.paint);
            if (png != null) {
              return Image.memory(png, gaplessPlayback: true);
            }
            // The paint's color until the 3D picture is ready.
            return Center(
              child: Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: item.paint.color,
                  shape: BoxShape.circle,
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
              ),
            );
          },
        ),
      ),
      title: Text(item.part.label),
      subtitle: Text(
        '${item.paint.finish.label} · ${colorToHex(item.paint.color)} · '
        '${formatPrice(item.price)}',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '减少',
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: () => onCount(item.count - 1),
          ),
          Text('${item.count}', style: theme.textTheme.bodyMedium),
          IconButton(
            tooltip: '增加',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => onCount(item.count + 1),
          ),
        ],
      ),
    );
  }
}

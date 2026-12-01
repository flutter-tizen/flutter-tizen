// Copyright 2026 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tizen/src/rendering/platform_view.dart';
import 'package:flutter_tizen/src/services/platform_views.dart';

class _Controller extends Fake implements TextureTizenViewController {
  _Controller([this.viewId = 0]);

  final sizes = <Size>[];
  final offsets = <Offset>[];

  @override
  bool get isCreated => false;

  @override
  final int viewId;

  @override
  void addOnPlatformViewCreatedListener(void Function(int) listener) {}

  @override
  void removeOnPlatformViewCreatedListener(void Function(int) listener) {}

  @override
  Future<Size> setSize(Size size) async {
    sizes.add(size);
    return size;
  }

  @override
  Future<void> setOffset(Offset offset) async => offsets.add(offset);
}

void main() {
  testWidgets('controller receives geometry only after the first layout', (tester) async {
    final controller = _Controller();
    final box = RenderTizenView(
      viewController: _Controller(),
      hitTestBehavior: PlatformViewHitTestBehavior.opaque,
      gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{},
    );
    final owner = PipelineOwner()..rootNode = box;
    box.controller = controller;
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(controller.sizes, isEmpty);
    expect(controller.offsets, isEmpty);

    const size = Size(20, 30);
    box.layout(BoxConstraints.tight(size));
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(controller.sizes, <Size>[size]);
    expect(controller.offsets, <Offset>[Offset.zero]);
    owner.rootNode = null;
    box.dispose();
    owner.dispose();
  });

  test('a new controller replaces the one used for semantics', () {
    final box = RenderTizenView(
      viewController: _Controller(),
      hitTestBehavior: PlatformViewHitTestBehavior.opaque,
      gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{},
    );
    box.controller = _Controller(1);
    final config = SemanticsConfiguration();
    box.describeSemanticsConfiguration(config);
    expect(config.platformViewId, 1);
    box.dispose();
  });
}

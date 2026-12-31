// Copyright 2026 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

using System;
using System.Runtime.InteropServices;
using Xunit;

namespace Tizen.Flutter.Embedding.Tests
{
    public class FlutterEngineGroupTests
    {
        private sealed class TestEngineHandle : FlutterDesktopEngine
        {
            public TestEngineHandle()
            {
                SetHandle(new IntPtr(1));
            }
        }

        [Fact]
        public void SpawnedEngineIsAlreadyRunning()
        {
            var engine = new FlutterEngine(new TestEngineHandle(), null);

            Assert.True(engine.IsValid);
            Assert.True(engine.Run());
        }

        [Fact]
        public void NewGroupHasNoEngines()
        {
            using (var group = new FlutterEngineGroup())
            {
                Assert.Equal(0, group.EngineCount);
                Assert.Null(group.GetEngine(0));
            }
        }

        [Theory]
        [InlineData(null)]
        [InlineData("")]
        public void EmptyInitialRouteReturnsNull(string initialRoute)
        {
            using (var group = new FlutterEngineGroup())
            {
                Assert.Null(group.CreateAndRunEngine(initialRoute: initialRoute));
                Assert.Equal(0, group.EngineCount);
            }
        }

        [Fact]
        public void InvalidEngineIndexReturnsNull()
        {
            using (var group = new FlutterEngineGroup())
            {
                Assert.Null(group.GetEngine(-1));
                Assert.Null(group.GetEngine(1));
            }
        }

        [Fact]
        public void DisposeIsIdempotent()
        {
            var group = new FlutterEngineGroup();
            group.Dispose();
            group.Dispose();

            Assert.Equal(0, group.EngineCount);
        }

        [Fact]
        public void CreateAfterDisposeThrows()
        {
            var group = new FlutterEngineGroup();
            group.Dispose();

            Assert.Throws<ObjectDisposedException>(() => group.CreateAndRunEngine());
        }

        [Fact]
        public void SpawnConfigHasNativeLayout()
        {
            int expectedSize = IntPtr.Size == 8 ? 48 : 24;

            Assert.Equal(expectedSize, Marshal.SizeOf<Interop.FlutterDesktopSpawnConfig>());
            Assert.Equal(new IntPtr(4 * IntPtr.Size),
                Marshal.OffsetOf<Interop.FlutterDesktopSpawnConfig>("dart_entrypoint_argc"));
        }
    }
}

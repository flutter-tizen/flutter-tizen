// Copyright 2026 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using static Tizen.Flutter.Embedding.Interop;

namespace Tizen.Flutter.Embedding
{
    /// <summary>
    /// Owns a parent engine and engines spawned from it.
    /// </summary>
    /// <remarks>
    /// All spawned engines share the parent's isolate group and graphics context.
    /// Engines run their UI isolates on separate threads because spawning requires
    /// independent task runners. Returned engines remain valid until the group is
    /// disposed. Destroy all views associated with these engines before disposing
    /// the group. Child engines are shut down in reverse creation order, before
    /// their parent.
    /// </remarks>
    public class FlutterEngineGroup : IDisposable
    {
        private readonly string _assetsPath;
        private readonly string _icuDataPath;
        private readonly string _aotLibraryPath;
        private readonly List<FlutterEngine> _engines = new List<FlutterEngine>();
        private bool _disposed;

        /// <summary>
        /// Creates a group using the standard application bundle paths.
        /// </summary>
        public FlutterEngineGroup()
            : this("../res/flutter_assets", "../res/icudtl.dat", "../lib/libapp.so")
        {
        }

        /// <summary>
        /// Creates a group using explicit application bundle paths.
        /// </summary>
        public FlutterEngineGroup(string assetsPath, string icuDataPath, string aotLibraryPath)
        {
            _assetsPath = assetsPath;
            _icuDataPath = icuDataPath;
            _aotLibraryPath = aotLibraryPath;
        }

        /// <summary>
        /// Gets the number of engines in creation order.
        /// </summary>
        public int EngineCount => _engines.Count;

        /// <summary>
        /// Creates and runs the parent engine, or spawns an already-running child
        /// engine if the parent exists.
        /// </summary>
        /// <remarks>
        /// The returned engine is owned by this group. Do not call
        /// <see cref="FlutterEngine.Shutdown"/> on it. <paramref name="initialRoute"/>
        /// must not be null or empty and applies to spawned engines; the parent
        /// engine always uses the default route.
        /// </remarks>
        /// <returns>The new engine, or null if creation fails.</returns>
        public FlutterEngine CreateAndRunEngine(
            string dartEntrypoint = "", List<string> dartEntrypointArgs = null,
            string initialRoute = "/")
        {
            ThrowIfDisposed();
            if (string.IsNullOrEmpty(initialRoute))
            {
                return null;
            }

            if (_engines.Count == 0)
            {
                var engine = new FlutterEngine(
                    _assetsPath, _icuDataPath, _aotLibraryPath, dartEntrypoint,
                    dartEntrypointArgs, FlutterUIThreadPolicy.RunOnSeparateThread);
                if (!engine.IsValid || !engine.Run())
                {
                    engine.Shutdown();
                    return null;
                }
                _engines.Add(engine);
                return engine;
            }

            dartEntrypointArgs = dartEntrypointArgs ?? new List<string>();
            using (var entrypointArgs = new StringArray(dartEntrypointArgs))
            {
                var config = new FlutterDesktopSpawnConfig
                {
                    struct_size = new UIntPtr((uint)Marshal.SizeOf<FlutterDesktopSpawnConfig>()),
                    dart_entrypoint = string.IsNullOrEmpty(dartEntrypoint) ? null : dartEntrypoint,
                    initial_route = initialRoute,
                    dart_entrypoint_argc = entrypointArgs.Length,
                    dart_entrypoint_argv = entrypointArgs.Handle,
                };

                FlutterDesktopEngine child = FlutterDesktopEngineSpawn(_engines[0].Engine, config);
                if (child.IsInvalid)
                {
                    return null;
                }

                var engine = new FlutterEngine(child, _engines[0].Arguments);
                _engines.Add(engine);
                return engine;
            }
        }

        /// <summary>
        /// Returns an engine by creation order, or null if the index is out of range.
        /// Index zero is the parent engine.
        /// </summary>
        public FlutterEngine GetEngine(int index)
        {
            if (index < 0 || index >= _engines.Count)
            {
                return null;
            }
            return _engines[index];
        }

        /// <summary>
        /// Shuts down all engines owned by this group.
        /// </summary>
        public void Dispose()
        {
            if (_disposed)
            {
                return;
            }

            for (int i = _engines.Count - 1; i >= 0; i--)
            {
                _engines[i].Shutdown();
            }
            _engines.Clear();
            _disposed = true;
            GC.SuppressFinalize(this);
        }

        private void ThrowIfDisposed()
        {
            if (_disposed)
            {
                throw new ObjectDisposedException(nameof(FlutterEngineGroup));
            }
        }
    }
}

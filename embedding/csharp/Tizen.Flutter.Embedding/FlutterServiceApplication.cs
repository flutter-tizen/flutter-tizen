// Copyright 2021 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

using System;
using System.Diagnostics;
using System.Text;
using System.Threading.Tasks;
using Tizen.Applications;

namespace Tizen.Flutter.Embedding
{
    /// <summary>
    /// The app base class for headless Flutter execution.
    /// </summary>
    public class FlutterServiceApplication : ServiceApplication, IPluginRegistry
    {
        /// <summary>
        /// The optional entrypoint in the Dart project. Defaults to main() if the value is empty.
        /// </summary>
        public string DartEntrypoint { get; set; } = string.Empty;

        /// <summary>
        /// The thread policy for running the UI isolate. Defaults to <see cref="FlutterUIThreadPolicy.Default"/>.
        /// See <see cref="FlutterUIThreadPolicy"/> for details.
        /// </summary>
        protected FlutterUIThreadPolicy UIThreadPolicy { get; set; } = FlutterUIThreadPolicy.Default;

        /// <summary>
        /// Whether the app has started.
        /// </summary>
        public bool IsRunning => Engine != null;

        /// <summary>
        /// The Flutter engine instance.
        /// </summary>
        internal FlutterEngine Engine { get; private set; } = null;

        /// <InheritDoc/>
        public override void Run(string[] args)
        {
            // Log any unhandled exception.
            AppDomain.CurrentDomain.UnhandledException += (s, e) =>
            {
                var exception = e.ExceptionObject as Exception;
                TizenLog.Error($"Unhandled exception: {exception}");
            };

            base.Run(args);
        }

        /// <InheritDoc/>
        public FlutterDesktopPluginRegistrar GetRegistrarForPlugin(string pluginName)
        {
            if (IsRunning)
            {
                return Engine.GetRegistrarForPlugin(pluginName);
            }
            return new FlutterDesktopPluginRegistrar();
        }

        /// <InheritDoc/>
        protected override void OnCreate()
        {
            base.OnCreate();

            Engine = new FlutterEngine(DartEntrypoint, uiThreadPolicy: UIThreadPolicy);
            if (!Engine.IsValid)
            {
                throw new Exception("Could not create a Flutter engine.");
            }

            // The embedder handles the platform channel only for engines with a view,
            // so a service app has to handle SystemNavigator.pop by itself.
            DefaultBinaryMessenger.Instance.SetMessageHandler("flutter/platform", OnPlatformMessage);

            if (!Engine.Run())
            {
                throw new Exception("Could not run a Flutter engine.");
            }
        }

        private Task<byte[]> OnPlatformMessage(byte[] message)
        {
            // The channel uses the JSON method codec.
            if (message == null || !Encoding.UTF8.GetString(message).Contains("\"method\":\"SystemNavigator.pop\""))
            {
                return Task.FromResult<byte[]>(null);
            }
            Exit();
            return Task.FromResult(Encoding.UTF8.GetBytes("[null]"));
        }

        /// <InheritDoc/>
        protected override void OnTerminate()
        {
            base.OnTerminate();

            Debug.Assert(IsRunning);

            DotnetPluginRegistry.Instance.RemoveAllPlugins();

            Engine.Shutdown();
            Engine = null;
        }

        /// <InheritDoc/>
        protected override void OnAppControlReceived(AppControlReceivedEventArgs e)
        {
            Debug.Assert(IsRunning);

            Engine.NotifyAppControl(e.ReceivedAppControl);
        }

        /// <InheritDoc/>
        protected override void OnLowMemory(LowMemoryEventArgs e)
        {
            base.OnLowMemory(e);

            Debug.Assert(IsRunning);

            Engine.NotifyLowMemoryWarning();
        }

        /// <InheritDoc/>
        protected override void OnLocaleChanged(LocaleChangedEventArgs e)
        {
            base.OnLocaleChanged(e);

            Debug.Assert(IsRunning);

            Engine.NotifyLocaleChange();
        }

        /// <InheritDoc/>
        protected override void OnRegionFormatChanged(RegionFormatChangedEventArgs e)
        {
            base.OnRegionFormatChanged(e);

            Debug.Assert(IsRunning);

            Engine.NotifyLocaleChange();
        }
    }
}

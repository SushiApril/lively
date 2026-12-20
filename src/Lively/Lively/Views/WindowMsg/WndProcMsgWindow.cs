using Lively.Common.Helpers.Pinvoke;
using System;
using System.Windows.Forms;

namespace Lively.Views.WindowMsg
{
    public sealed class WndProcMsgWindow : NativeWindow
    {
        public event EventHandler TaskbarCreated;
        public event EventHandler<WindowMessageEventArgs> WindowMessageReceived;

        private readonly int WM_TASKBARCREATED = NativeMethods.RegisterWindowMessage("TaskbarCreated");

        public void Start()
        {
            // A hidden top-level window receives the shell and display broadcasts.
            CreateHandle(new CreateParams { Caption = "Lively WndProc" });
        }

        protected override void WndProc(ref Message message)
        {
            if (message.Msg == WM_TASKBARCREATED)
            {
                TaskbarCreated?.Invoke(this, EventArgs.Empty);
                return;
            }

            if ((NativeMethods.WM)message.Msg is NativeMethods.WM.DISPLAYCHANGE or NativeMethods.WM.QUERYENDSESSION or NativeMethods.WM.ENDSESSION)
            {
                var args = new WindowMessageEventArgs(message.HWnd, (uint)message.Msg, message.WParam, message.LParam);
                WindowMessageReceived?.Invoke(this, args);
                if (args.Handled)
                {
                    message.Result = args.Result;
                    return;
                }
            }

            base.WndProc(ref message);
        }
    }

    public class WindowMessageEventArgs : EventArgs
    {
        public IntPtr Hwnd { get; }
        public uint Message { get; }
        public IntPtr WParam { get; }
        public IntPtr LParam { get; }
        public bool Handled { get; set; }
        public IntPtr Result { get; set; } = IntPtr.Zero;

        public WindowMessageEventArgs(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam)
        {
            Hwnd = hwnd;
            Message = message;
            WParam = wParam;
            LParam = lParam;
        }
    }
}

// Small Win32 helpers for the dark theme. Compiled into PrecinctModPicker.exe, or loaded with Add-Type
// when ModPicker.ps1 runs as a plain script. C# 5 only (the compiler that ships with .NET Framework 4).
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public static class PmpNative
{
    [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)]
    private static extern int SetWindowTheme(IntPtr hWnd, string appName, string idList);

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

    [DllImport("user32.dll")]
    private static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);

    [DllImport("user32.dll")]
    private static extern bool RedrawWindow(IntPtr hWnd, IntPtr rect, IntPtr region, uint flags);

    private const int LVM_GETHEADER = 0x101F;
    private const int WM_NCACTIVATE = 0x0086;

    public static bool Dark;
    public static Color HeaderBack = SystemColors.Control;
    public static Color HeaderFore = SystemColors.ControlText;
    public static Color HeaderLine = SystemColors.ControlDark;

    // Dark caption bar (Windows 10 1809+ / 11). Attribute 20 on 20H1+, 19 on older builds.
    public static void SetDarkTitleBar(Form form, bool dark)
    {
        try
        {
            int v = dark ? 1 : 0;
            if (DwmSetWindowAttribute(form.Handle, 20, ref v, 4) != 0) DwmSetWindowAttribute(form.Handle, 19, ref v, 4);
            if (form.Visible)
            {
                // The caption keeps its old colors until the non-client area repaints: flip the
                // activation state there and back, then redraw the frame.
                IntPtr active = (Form.ActiveForm == form) ? (IntPtr)1 : IntPtr.Zero;
                IntPtr other = (active == IntPtr.Zero) ? (IntPtr)1 : IntPtr.Zero;
                SendMessage(form.Handle, WM_NCACTIVATE, other, IntPtr.Zero);
                SendMessage(form.Handle, WM_NCACTIVATE, active, IntPtr.Zero);
                SetWindowPos(form.Handle, IntPtr.Zero, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0004 | 0x0010 | 0x0020);
                RedrawWindow(form.Handle, IntPtr.Zero, IntPtr.Zero, 0x0400 | 0x0001 | 0x0100);   // FRAME | INVALIDATE | UPDATENOW
            }
        }
        catch { }
    }

    // Dark scrollbars for text boxes, grids and lists.
    public static void SetControlTheme(Control c, bool dark)
    {
        try { SetWindowTheme(c.Handle, dark ? "DarkMode_Explorer" : "Explorer", null); } catch { }
    }

    public static void ThemeListView(ListView lv, bool dark)
    {
        if (!lv.OwnerDraw)
        {
            lv.OwnerDraw = true;
            lv.DrawColumnHeader += DrawHeader;
            lv.DrawItem += delegate(object s, DrawListViewItemEventArgs e) { if (!Dark) e.DrawDefault = true; };
            lv.DrawSubItem += DrawSubItem;
        }
        try
        {
            SetWindowTheme(lv.Handle, dark ? "DarkMode_Explorer" : "Explorer", null);
            IntPtr header = SendMessage(lv.Handle, LVM_GETHEADER, IntPtr.Zero, IntPtr.Zero);
            if (header != IntPtr.Zero) SetWindowTheme(header, dark ? "DarkMode_ItemsView" : "ItemsView", null);
        }
        catch { }
        lv.Invalidate(true);
    }

    public static Color SelectBack = SystemColors.Highlight;
    public static Color SelectFore = SystemColors.HighlightText;

    // Dark mode draws rows itself: the system draws an unfocused selection as a white bar.
    private static void DrawSubItem(object sender, DrawListViewSubItemEventArgs e)
    {
        if (!Dark) { e.DrawDefault = true; return; }
        ListView lv = (ListView)sender;
        Rectangle r = e.Bounds;
        if (e.ColumnIndex == 0 && e.Header != null) r.Width = e.Header.Width;   // column 0 reports the whole row
        bool sel = e.Item.Selected;
        using (SolidBrush b = new SolidBrush(sel ? SelectBack : lv.BackColor)) e.Graphics.FillRectangle(b, r);
        Color fore = sel ? SelectFore : (e.Item.UseItemStyleForSubItems ? e.Item.ForeColor : e.SubItem.ForeColor);
        Rectangle t = new Rectangle(r.X + 5, r.Y, Math.Max(0, r.Width - 8), r.Height);
        TextRenderer.DrawText(e.Graphics, e.SubItem.Text, lv.Font, t, fore,
            TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine);
    }

    private static void DrawHeader(object sender, DrawListViewColumnHeaderEventArgs e)
    {
        if (!Dark) { e.DrawDefault = true; return; }
        using (SolidBrush b = new SolidBrush(HeaderBack)) e.Graphics.FillRectangle(b, e.Bounds);
        using (Pen p = new Pen(HeaderLine))
        {
            e.Graphics.DrawLine(p, e.Bounds.Right - 1, e.Bounds.Top + 4, e.Bounds.Right - 1, e.Bounds.Bottom - 5);
            e.Graphics.DrawLine(p, e.Bounds.Left, e.Bounds.Bottom - 1, e.Bounds.Right, e.Bounds.Bottom - 1);
        }
        Rectangle r = new Rectangle(e.Bounds.X + 6, e.Bounds.Y, Math.Max(0, e.Bounds.Width - 10), e.Bounds.Height);
        TextRenderer.DrawText(e.Graphics, e.Header.Text, e.Font, r, HeaderFore,
            TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
    }
}

// WinForms view only. Loaded on demand by Window.ps1, including on Windows PowerShell 5.1.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace ApiSwitch {
    internal static class Ui {
        public static Color Ink = C("#17263B"), Muted = C("#607188"), Line = C("#DFE5ED"),
            Canvas = C("#F3F6FA"), Navy = C("#132136"), SideText = C("#B8C6D9"), Mint = C("#62E6CA"),
            Teal = C("#00796E"), White = Color.White;
        public static bool Dark;
        public static void SetTheme(bool dark) {
            Dark=dark;
            Ink=C(dark ? "#E3ECF7":"#17263B"); Muted=C(dark ? "#A7B9D0":"#607188");
            Line=C(dark ? "#304258":"#DFE5ED"); Canvas=C(dark ? "#0F1A29":"#F3F6FA");
            Teal=dark ? Mint : C("#00796E"); White=dark ? C("#1B2B40") : Color.White;
        }
        public static Color Failure {get {return C(Dark ? "#FF99A0":"#B93646");}}
        public static Color C(string hex) { return ColorTranslator.FromHtml(hex); }

        public static void Box(Graphics g, Rectangle r, int radius, Color fill, Color line) {
            if (r.Width < 2 || r.Height < 2) return;
            int d = Math.Min(radius * 2, Math.Min(r.Width - 1, r.Height - 1));
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (GraphicsPath path = new GraphicsPath()) {
                path.AddArc(r.X, r.Y, d, d, 180, 90);
                path.AddArc(r.Right - d - 1, r.Y, d, d, 270, 90);
                path.AddArc(r.Right - d - 1, r.Bottom - d - 1, d, d, 0, 90);
                path.AddArc(r.X, r.Bottom - d - 1, d, d, 90, 90);
                path.CloseFigure();
                using (Brush b = new SolidBrush(fill)) g.FillPath(b, path);
                if (line != Color.Transparent) using (Pen p = new Pen(line)) g.DrawPath(p, path);
            }
        }

        public static void Write(Graphics g, string s, Font f, Color c, Rectangle r, bool right = false) {
            if (r.Width <= 0 || String.IsNullOrEmpty(s)) return;
            TextRenderer.DrawText(g, s, f, r, c, TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix |
                TextFormatFlags.NoPadding | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine |
                (right ? TextFormatFlags.Right : TextFormatFlags.Left));
        }
        public static int Width(string s, Font font) {
            return TextRenderer.MeasureText(s, font, Size.Empty, TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding).Width;
        }
        // All line art uses the same 24-unit grid; no installed icon font is required.
        public static void Icon(Graphics g, string icon, Color color, int x, int y, int size) {
            if (String.IsNullOrEmpty(icon)) return;
            GraphicsState state = g.Save();
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TranslateTransform(x, y);
            g.ScaleTransform(size / 24f, size / 24f);
            using (Pen p = new Pen(color, 1.9f)) {
                p.StartCap = p.EndCap = LineCap.Round;
                p.LineJoin = LineJoin.Round;
                switch (icon) {
                    case "dots":
                        using(Brush b=new SolidBrush(color)) for (int i=3;i<=19;i+=8) g.FillEllipse(b,i-2,10,4,4); break;
                    case "search":
                        g.DrawEllipse(p,3,3,13,13);g.DrawLine(p,14,14,21,21);break;
                    case "swap":
                        p.Width = 2.3f;
                        g.DrawLines(p, new Point[]{new Point(3,8),new Point(20,8),new Point(15,3)});
                        g.DrawLines(p, new Point[]{new Point(21,16),new Point(4,16),new Point(9,21)}); break;
                    case "codex":
                        p.Width = 2.3f;
                        g.DrawLines(p, new Point[]{new Point(4,6),new Point(10,12),new Point(4,18)});
                        g.DrawLine(p, 12,18,20,18); break;
                    case "claudecode":
                        g.TranslateTransform(12,12);
                        for(int i=0;i<6;i++){g.DrawLine(p,0,-10,0,10);g.RotateTransform(30);}
                        break;
                    case "add": g.DrawLine(p,5,12,19,12); g.DrawLine(p,12,5,12,19); break;
                    case "down": g.DrawLine(p,6,9,12,15); g.DrawLine(p,12,15,18,9); break;
                    case "right": g.DrawLine(p,9,6,15,12); g.DrawLine(p,15,12,9,18); break;
                    case "tray":
                        g.DrawLine(p,12,3,12,14); g.DrawLine(p,7,9,12,14); g.DrawLine(p,17,9,12,14);
                        g.DrawLine(p,3,15,3,20);g.DrawLine(p,3,20,21,20);g.DrawLine(p,21,20,21,15); break;
                    case "key":
                        g.DrawEllipse(p,12,3,9,9); g.DrawLine(p,13,11,4,20);
                        g.DrawLine(p,4,20,7,20);g.DrawLine(p,7,17,9,19);break;
                    case "server":
                        for(int i=4;i<=14;i+=10){g.DrawRectangle(p,3,i,18,6);g.DrawLine(p,6,i+3,7,i+3);}
                        break;
                    case "reload":
                        g.DrawArc(p,3,3,18,18,-43,294);g.DrawLine(p,19,3,19,8);g.DrawLine(p,19,8,14,8); break;
                    case "pulse":
                        g.DrawLines(p,new Point[]{new Point(2,12),new Point(7,12),new Point(10,4),new Point(14,20),new Point(17,12),new Point(22,12)});break;
                    case "tune":
                        g.DrawLine(p,3,7,6,7);g.DrawEllipse(p,6,4,6,6);g.DrawLine(p,12,7,21,7);
                        g.DrawLine(p,3,17,12,17);g.DrawEllipse(p,12,14,6,6);g.DrawLine(p,18,17,21,17);break;
                    case "check":
                        g.DrawEllipse(p,3,3,18,18);g.DrawLine(p,8,12,11,15);g.DrawLine(p,11,15,16,9); break;
                    case "alert":
                        g.DrawEllipse(p,3,3,18,18);g.DrawLine(p,12,7,12,13);g.DrawLine(p,12,16,12,16.5f);break;
                    case "delete":
                        g.DrawLine(p,3,6,21,6);g.DrawLine(p,9,3,15,3);g.DrawLine(p,6,6,7,21);
                        g.DrawLine(p,18,6,17,21);g.DrawLine(p,7,21,17,21);g.DrawLine(p,10,10,10,17);g.DrawLine(p,14,10,14,17);break;
                    case "eye": case "hide":
                        g.DrawBezier(p,2,12,7,3,17,3,22,12);g.DrawBezier(p,2,12,7,21,17,21,22,12);
                        g.DrawEllipse(p,9,9,6,6);if(icon=="hide")g.DrawLine(p,4,3,20,21);break;
                    case "lock":
                        g.DrawRectangle(p,5,10,14,11);g.DrawArc(p,8,3,8,10,180,180);
                        g.DrawLine(p,8,8,8,10);g.DrawLine(p,16,8,16,10);g.DrawLine(p,12,14,12,17);break;
                    case "play": g.DrawPolygon(p,new Point[]{new Point(6,4),new Point(20,12),new Point(6,20)});break;
                }
            }
            g.Restore(state);
        }
    }

    internal class Surface : Panel {
        public Color Fill = Ui.White, Stroke = Ui.Line;
        public int Radius = 12;
        public Surface() { DoubleBuffered = true; ResizeRedraw = true; }
        protected override void OnPaint(PaintEventArgs e) {
            Ui.Box(e.Graphics, ClientRectangle, Radius, Fill, Stroke);
            base.OnPaint(e);
        }
    }

    public sealed class ActionButton : Button {
        public string Glyph, Kind;
        private bool hover, pressed;
        public ActionButton(string text, string icon, string kind) {
            Text = text; Glyph = icon; Kind = kind;
            FlatStyle = FlatStyle.Flat; FlatAppearance.BorderSize = 0;
            UseVisualStyleBackColor = false; DoubleBuffered = true; Cursor = Cursors.Hand;
            AccessibleRole = AccessibleRole.PushButton;
        }
        protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
        protected override void OnMouseLeave(EventArgs e) { hover = pressed = false; Invalidate(); base.OnMouseLeave(e); }
        protected override void OnMouseDown(MouseEventArgs e) { pressed = true; Invalidate(); base.OnMouseDown(e); }
        protected override void OnMouseUp(MouseEventArgs e) { pressed = false; Invalidate(); base.OnMouseUp(e); }
        protected override void OnPaint(PaintEventArgs e) {
            Graphics g = e.Graphics;
            g.Clear(BackColor);
            bool hot = Enabled && hover;
            Color bg = hot ? Ui.C("#F5FAFC") : Ui.White, fg = Ui.Ink, border = hot ? Ui.C("#A8BACA") : Ui.C("#D5DDE7");
            switch (Kind) {
                case "primary":
                    bg = Ui.C(pressed ? "#005B54" : hot ? "#006B60" : "#00796E");
                    fg = Color.White; border = Color.Transparent; break;
                case "destructive":
                    bg = Ui.C(hot ? "#9D293B" : "#B93646");
                    fg = Color.White; border = Color.Transparent; break;
                case "side": case "bottom":
                    fg = Color.White; bg = Ui.C(hot ? "#304860" : Kind=="side" ? "#20334B" : "#132136");
                    border = Ui.C(Kind=="side" ? "#364B62" : "#304158"); break;
                case "danger": case "plain":
                    fg = Kind=="danger" ? Ui.C("#BB454E") : Ui.Muted;
                    bg = hot ? Ui.C(Kind=="danger" ? "#FFF0F0" : "#EDF3F8") : BackColor; border = Color.Transparent; break;
                case "test":
                    bg = Ui.C(hot ? "#D6F4EC" : "#E8F8F4"); fg = Ui.Teal; border = Color.Transparent;break;
            }
            if(Ui.Dark && Kind!="side" && Kind!="bottom" && Kind!="primary" && Kind!="destructive") {
                bg = hot ? Ui.C("#304761") : Kind=="test" ? Ui.C("#194349") : Ui.White;
                if(Kind=="outline") border=Ui.Line;
            }
            if(!Enabled) {
                if(Kind=="side" || Kind=="bottom") {bg=Ui.Navy;fg=Ui.C("#7D91AA");}
                else {bg=Ui.Dark ? Ui.Canvas : Ui.C("#F4F6F9");fg=Ui.Muted;border=Ui.Line;}
            }
            int unit = Math.Max(14, Font.Height - 2);
            Ui.Box(g, ClientRectangle, unit/2, bg, border);
            int icon = String.IsNullOrEmpty(Glyph) ? 0 : unit;
            int gap = icon == 0 ? 0 : unit/3;
            string faceText = Text;
            int start = Math.Max(2, (Width - Ui.Width(faceText, Font) - icon - gap)/2);
            Ui.Icon(g,Glyph,fg,start,(Height-icon)/2,icon);
            start += icon+gap;
            Ui.Write(g,faceText,Font,fg,new Rectangle(start,0,Width-start-2,Height));
            if(Focused && ShowFocusCues) ControlPaint.DrawFocusRectangle(g,Rectangle.Inflate(ClientRectangle,-4,-4),fg,bg);
        }
    }

    // Shared by the editor, the hidden tray and the separate restart worker.
    public sealed class Notice : Form {
        readonly float scale;
        readonly Font heading;
        int U(int n) { return (int)Math.Round(n*scale); }
        ActionButton AddButton(string label,string icon,string kind,int x,int y,int width) {
            ActionButton b=new ActionButton(label,icon,kind){BackColor=Ui.White};
            b.SetBounds(x,y,width,U(38));
            Controls.Add(b);
            return b;
        }
        public Notice(string title,string route,string message,string tone,string confirm,string dismiss,string details) {
            AutoScaleMode=AutoScaleMode.None;
            using(Graphics g=Graphics.FromHwnd(IntPtr.Zero)) scale=g.DpiX/96f;
            Font=new Font("Microsoft YaHei UI",U(14),FontStyle.Regular,GraphicsUnit.Pixel);
            heading=new Font("Microsoft YaHei UI",U(20),FontStyle.Bold,GraphicsUnit.Pixel);
            Text="API Switch";
            ShowIcon=MaximizeBox=MinimizeBox=false;
            FormBorderStyle=FormBorderStyle.FixedDialog;
            BackColor=Ui.White; ForeColor=Ui.Ink;
            Rectangle area=Screen.FromPoint(Cursor.Position).WorkingArea;
            int pad=U(24),w=Math.Min(U(520),area.Width-U(32)),inside=w-2*pad;
            bool danger=tone=="error", warn=tone=="warning", choice=!String.IsNullOrEmpty(confirm);
            Color accent=danger ? Ui.Failure : warn ? Ui.C(Ui.Dark ? "#F7C676":"#A45B09") : Ui.Teal;
            Color tint=danger ? Ui.C(Ui.Dark ? "#462B39":"#FDECEE") : warn ? Ui.C(Ui.Dark ? "#44382B":"#FFF3DC") : Ui.C(Ui.Dark ? "#194349":"#DCF5EE");
            string glyph=danger || warn ? "alert" : tone=="info" ? "pulse" : "check";
            Paint+=delegate(object s,PaintEventArgs e) {
                Ui.Box(e.Graphics,new Rectangle(pad,pad,U(44),U(44)),U(13),tint,Color.Transparent);
                Ui.Icon(e.Graphics,glyph,accent,pad+U(9),pad+U(9),U(26));
            };
            bool subtitle=!String.IsNullOrEmpty(route);
            int x=pad+U(58);
            Label name=new Label{Font=heading,Text=title,UseMnemonic=false,AutoEllipsis=true,TextAlign=ContentAlignment.MiddleLeft};
            name.SetBounds(x,pad+(subtitle ? -U(4):U(5)),w-x-pad,U(33)); Controls.Add(name);
            if(subtitle) {
                Label sub=new Label{Text=route,UseMnemonic=false,ForeColor=Ui.Muted,AutoEllipsis=true};
                sub.SetBounds(x,pad+U(28),w-x-pad,U(23)); Controls.Add(sub);
            }
            int y=pad+U(44)+U(22);
            if(!String.IsNullOrEmpty(message)) {
                int textW=inside-U(30);
                string[] rows=message.Replace("\r\n","\n").Split('\n');
                int[] heights=new int[rows.Length];
                int height=0;
                for(int i=0;i<rows.Length;i++) {
                    heights[i]=rows[i].Length==0 ? U(6) : TextRenderer.MeasureText(rows[i],Font,new Size(textW,Int32.MaxValue),
                        TextFormatFlags.WordBreak|TextFormatFlags.NoPrefix|TextFormatFlags.TextBoxControl).Height+U(9);
                    height+=heights[i];
                }
                if(height>U(168) || message.Length>320) {
                    details=message+(String.IsNullOrEmpty(details) ? "" : "\r\n\r\n"+details);
                    message="";
                } else {
                    Surface block=new Surface{BackColor=Ui.White,Fill=Ui.Canvas,Stroke=Color.Transparent,Radius=U(10)};
                    block.SetBounds(pad,y,inside,height+U(22)); Controls.Add(block);
                    int offset=U(11);
                    for(int i=0;i<rows.Length;i++) {
                        Label line=new Label{BackColor=Ui.Canvas,Text=rows[i],UseMnemonic=false,TextAlign=ContentAlignment.MiddleLeft};
                        line.SetBounds(U(15),offset,textW,heights[i]); block.Controls.Add(line);
                        offset+=heights[i];
                    }
                    y+=block.Height+U(20);
                }
            }
            int closedY=y;
            bool hasDetails=!String.IsNullOrEmpty(details);
            bool expanded=hasDetails && String.IsNullOrEmpty(message);
            int extra=Math.Max(U(90),Math.Min(U(246),area.Height-closedY-U(130)));
            ActionButton safe=AddButton(dismiss,"","primary",w-pad-U(128),y,U(128));
            safe.DialogResult=DialogResult.Cancel;
            AcceptButton=CancelButton=safe;
            ActiveControl=safe;
            ActionButton action=null;
            if(choice) {
                action=AddButton(confirm,confirm=="重启并自检" ? "reload" : "",danger ? "destructive":"outline",safe.Left-U(152),y,U(142));
                action.DialogResult=DialogResult.OK;
            }
            if(hasDetails) {
                Surface panel=new Surface{BackColor=Ui.White,Fill=Ui.Canvas,Radius=U(10)};
                panel.SetBounds(pad,y,inside,extra-U(18)); Controls.Add(panel);
                TextBox report=new TextBox{Multiline=true,ReadOnly=true,WordWrap=true,ScrollBars=ScrollBars.Vertical,
                    BackColor=Ui.Canvas,ForeColor=Ui.Ink,BorderStyle=BorderStyle.None,AccessibleName="详细报告",Text=details};
                report.SetBounds(U(12),U(12),inside-U(24),panel.Height-U(24)); panel.Controls.Add(report);
                panel.Visible=expanded;
                if(expanded) y+=extra;
                else {
                    ActionButton toggle=AddButton("查看详情","right","plain",pad-U(6),y,U(108));
                    toggle.Click+=delegate {
                        expanded=!expanded;
                        int next=closedY+(expanded ? extra : 0);
                        toggle.Text=expanded ? "收起详情":"查看详情";
                        toggle.Glyph=expanded ? "down":"right";
                        toggle.Top=safe.Top=next;
                        if(action!=null) action.Top=next;
                        panel.Visible=expanded;
                        ClientSize=new Size(w,next+U(60));
                        Rectangle work=Screen.FromControl(this).WorkingArea;
                        Top=Math.Max(work.Top,Math.Min(Top,work.Bottom-Height));
                    };
                }
            }
            safe.Top=y;
            if(action!=null) action.Top=y;
            ClientSize=new Size(w,y+U(60));
        }
        public static bool Ask(Form owner,string title,string route,string message,string tone,string confirm,string dismiss,string details) {
            using(Notice n=new Notice(title,route,message,tone,confirm,dismiss,details)) {
                n.ShowInTaskbar=owner==null;
                n.StartPosition=owner==null ? FormStartPosition.CenterScreen:FormStartPosition.CenterParent;
                return n.ShowDialog(owner)==DialogResult.OK;
            }
        }
        public static void SetTheme(bool dark) { Ui.SetTheme(dark); }
        protected override void Dispose(bool disposing) {
            if(disposing) { heading.Dispose(); Font.Dispose(); }
            base.Dispose(disposing);
        }
    }

    public sealed class RouteNode : TreeNode {
        public string Caption, Note, Glyph;
        public int Health;
        public bool Current, Pinned;
        public RouteNode(string text, string caption, string note, string glyph, int health, bool active) : base(text) {
            Caption = caption; Note = note; Glyph = glyph; Health = health; Current = active;
            ToolTipText = text;
        }
    }

    internal sealed class Routes : TreeView {
        private TreeNode over;
        public Font BoldFace, SmallFace;
        public Routes() {
            BorderStyle = BorderStyle.None; BackColor = Ui.Navy; ForeColor = Color.White;
            ShowLines = ShowRootLines = ShowPlusMinus = HideSelection = false;
            FullRowSelect = ShowNodeToolTips = true; DrawMode = TreeViewDrawMode.OwnerDrawAll;
            AccessibleName = "线路管理";
        }
        protected override CreateParams CreateParams {
            get { CreateParams p = base.CreateParams; p.Style |= 0x8000; return p; } // TVS_NOHSCROLL
        }
        protected override void OnResize(EventArgs e) { base.OnResize(e); Invalidate(); }
        protected override void OnMouseMove(MouseEventArgs e) {
            base.OnMouseMove(e);
            TreeNode n = GetNodeAt(e.Location);
            if (over != n) { over=n; Cursor = n==null ? Cursors.Default : Cursors.Hand; Invalidate(); }
        }
        protected override void OnMouseLeave(EventArgs e) { over=null; Invalidate(); base.OnMouseLeave(e); }
        protected override void OnNodeMouseClick(TreeNodeMouseClickEventArgs e) {
            if (e.Button==MouseButtons.Left && e.Node.Nodes.Count>0 && e.X < (e.Node.Level+2)*Indent) e.Node.Toggle();
            base.OnNodeMouseClick(e);
        }
        protected override void OnAfterSelect(TreeViewEventArgs e) { Invalidate(); base.OnAfterSelect(e); }
        protected override void OnDrawNode(DrawTreeNodeEventArgs e) {
            RouteNode n = e.Node as RouteNode;
            if (n==null || e.Bounds.Height<1) return;
            Graphics g=e.Graphics;
            int w=ClientSize.Width, y=e.Bounds.Y, h=e.Bounds.Height, u=Indent, mid=y+h/2;
            bool selected = n==SelectedNode;
            Color bg=selected ? Ui.C("#194349") : n==over ? Ui.C("#20344C") : Ui.Navy;
            using(Brush b=new SolidBrush(Ui.Navy)) g.FillRectangle(b,0,y,w,h);
            if(selected || n==over) Ui.Box(g,new Rectangle(0,y+1,w,h-2),u/2,bg,Color.Transparent);
            if(selected) Ui.Box(g,new Rectangle(0,mid-u/2,3,u),1,Ui.Mint,Color.Transparent);
            int x= u/2+n.Level*u;
            if(n.Level<2) {
                if(n.Nodes.Count>0) Ui.Icon(g,n.IsExpanded?"down":"right",Ui.SideText,x,mid-u/2,u);
                x+=u+3;
            } else { x += u+3; }
            Color fg=selected ? Ui.Mint : n.Level==0 || n.Current ? Color.White : Ui.SideText;
            Color icon = n.Level==0 ? (n.Glyph=="codex" ? Ui.Mint : Ui.C("#FFAB87")) :
                n.Pinned ? Ui.C("#FFD17B") : selected || n.Current ? Ui.Mint : Ui.C("#91A7BF");
            int size = n.Level==0 ? u+3 : u-1;
            if(n.Pinned) Ui.Write(g,"★",Font,icon,new Rectangle(x,y,size+2,h));
            else Ui.Icon(g,n.Glyph,icon,x,mid-size/2,size);
            x+=size+u/2;
            int end = w-u*2/3;
            Color status=n.Health>0 ? Ui.Mint : n.Health==-1 ? Ui.C("#FF99A0") :
                n.Health==-2 ? Ui.C("#FFD089") : Ui.C("#98ACC4");
            if(n.Note.Length>0) {
                int width=Math.Min(Ui.Width(n.Note,SmallFace)+2,w/3);
                Ui.Write(g,n.Note,SmallFace,status,new Rectangle(end-width,y,width,h),true);
                end-=width+u/2;
            }
            if(n.Level==2 && n.Health!=0) {
                g.SmoothingMode=SmoothingMode.AntiAlias;
                using(Brush b=new SolidBrush(status)) g.FillEllipse(b,end-u/3,mid-u/6,u/3,u/3);
                end-=u;
            }
            Font face = n.Level==0 || n.Current ? BoldFace : Font;
            int available=end-x-(n.Current?u+4:0);
            Ui.Write(g,n.Caption,face,fg,new Rectangle(x,y,available,h));
            if(n.Current) Ui.Icon(g,"check",Ui.Mint,x+Math.Min(available,Ui.Width(n.Caption,face))+5,mid-u/2,u);
            if(selected && Focused && ShowFocusCues)
                ControlPaint.DrawFocusRectangle(g,new Rectangle(5,y+4,w-10,h-8),Ui.Mint,bg);
        }
    }

    // Keep hints separate from the edit value, including in the password control on .NET Framework.
    internal sealed class HintBox : TextBox {
        private string hint;
        public string Hint {
            get { return hint; }
            set { hint=value; Invalidate(); }
        }
        protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
        protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
        protected override void WndProc(ref Message m) {
            base.WndProc(ref m);
            const int PaintMessage = 0x000F, PrintClient = 0x0318;
            if ((m.Msg!=PaintMessage && m.Msg!=PrintClient) || Focused || TextLength!=0 ||
                String.IsNullOrEmpty(hint)) return;
            using(Graphics g=m.WParam==IntPtr.Zero ? CreateGraphics() : Graphics.FromHdc(m.WParam))
                Ui.Write(g,hint,Font,Ui.Dark || ForeColor==Color.White ? Ui.SideText : Ui.C("#718197"),ClientRectangle);
        }
    }

    // Individual native controls retain tab navigation, password masking, keyboard shortcuts and UI Automation.
    public sealed class Desktop : Form {
        private readonly float scale;
        private readonly Font heading, brand, strong, small, metric;
        private readonly Panel sidebar, main, top, scroll, page, footer;
        private readonly Surface settings, results, current;
        private readonly Label crumb, title, section, count, report, date, hint, emptyTitle, emptyHelp;
        private readonly Label[] provider = new Label[2], active = new Label[2], names = new Label[4], values = new Label[4];
        private readonly ToolTip tips = new ToolTip();
        private readonly Field[] fields;
        private readonly Routes routes;
        private readonly Surface searchFrame;
        public readonly ActionButton First, AddRoute, Options, More, Details;
        public readonly TextBox Search;
        private bool dirty, busy, pending;
        private string badge="当前配置";
        private readonly Timer notice = new Timer {Interval=6000};
        public int SidebarWidth { get { return sidebar.Width; } }
        public void RestoreLayout(int width, int height, int side) {
            Rectangle bounds=Screen.FromPoint(Cursor.Position).WorkingArea;
            if(width>0 && height>0) Size=new Size(Math.Min(width,bounds.Width),Math.Min(height,bounds.Height));
            if(side>0) sidebar.Width=Math.Min(ClientSize.Width-U(534),Math.Max(U(266),side));
        }
        private readonly TextBox notes;
        private string mode = "none";
        private bool isCodex, matched, empty, ready;
        public readonly Label Status;
        public readonly TextBox Relay, BaseUrl, Group, Secret;
        public readonly ComboBox App, Model;
        public readonly ActionButton TestAll, Reload, Eye, Test, Save, UseKey, CancelEdit, Restart;
        public TreeView Tree { get { return routes; } }

        private int U(int n) { return (int)Math.Round(n*scale); }
        private Font Face(string name, int px, bool bold) {
            return new Font(name, U(px), bold ? FontStyle.Bold : FontStyle.Regular, GraphicsUnit.Pixel);
        }
        private Label Caption(Control parent, string text, Font face, Color color) {
            Label l = new Label { Font=face, Text=text, ForeColor=color, AutoEllipsis=true,
                UseMnemonic=false, TextAlign=ContentAlignment.MiddleLeft, BackColor=Color.Transparent };
            parent.Controls.Add(l);
            return l;
        }
        private ActionButton ButtonOn(Control parent,string text,string glyph,string kind) {
            ActionButton b = new ActionButton(text,glyph,kind);
            b.BackColor=parent is Surface ? Ui.White : parent.BackColor;
            b.Font=kind=="primary" ? strong : Font;
            parent.Controls.Add(b);
            return b;
        }
        private static Panel PanelOn(Control parent, Color color) {
            Panel p = new Panel { BackColor=color };
            parent.Controls.Add(p);
            return p;
        }
        private Surface Card() {
            Surface box = new Surface { BackColor=Ui.Canvas, Radius=U(13) };
            page.Controls.Add(box);
            return box;
        }
        private void DrawIcon(Graphics g,string glyph,Color color,int x,int y,int size) {
            Ui.Icon(g,glyph,color,U(x),U(y),U(size));
        }

        private sealed class Field {
            public Label Label;
            public Surface Frame;
            public Control Input;
        }
        private Field MakeField(string name, Control input) {
            Field f = new Field { Input=input, Label=Caption(settings,name,Font,Ui.Muted),
                Frame=new Surface{Stroke=Ui.Line,BackColor=Ui.White,Radius=U(7)} };
            settings.Controls.Add(f.Frame);
            input.AccessibleName=name;
            input.ForeColor=Ui.Ink;
            input.Font=Font;
            TextBox t=input as TextBox;
            if(t!=null) t.BorderStyle=BorderStyle.None;
            else ((ComboBox)input).FlatStyle=FlatStyle.Flat;
            f.Frame.Controls.Add(input);
            f.Frame.Enter+=delegate { f.Frame.Stroke=Ui.Teal; f.Frame.Invalidate(); };
            f.Frame.Leave+=delegate { f.Frame.Stroke=Ui.Line; f.Frame.Invalidate(); };
            f.Frame.Click+=delegate { input.Focus(); };
            return f;
        }

        public Desktop(string version) {
            AutoScaleMode=AutoScaleMode.None;
            using(Graphics g=Graphics.FromHwnd(IntPtr.Zero)) scale=g.DpiX/96f;
            Text="api_switch";
            StartPosition=FormStartPosition.CenterScreen;
            BackColor=Ui.Canvas;
            Font=Face("Microsoft YaHei UI",14,false);
            strong=Face("Microsoft YaHei UI",14,true);
            small=Face("Microsoft YaHei UI",12,false);
            metric=Face("Microsoft YaHei UI",16,true);
            brand=Face("Segoe UI",22,true);
            heading=Face("Microsoft YaHei UI",25,true);
            ForeColor=Ui.Ink;
            MinimumSize=new Size(U(870),U(522));
            Rectangle screen=Screen.FromPoint(Cursor.Position).WorkingArea;
            ClientSize=new Size(Math.Min(U(1100),screen.Width-U(36)),Math.Min(U(718),screen.Height-U(56)));
            main=PanelOn(this,Ui.Canvas); main.Dock=DockStyle.Fill;
            Splitter divider=new Splitter { Dock=DockStyle.Left,Width=U(4),MinSize=U(266),MinExtra=U(530),BackColor=Ui.Navy };
            Controls.Add(divider);
            sidebar=PanelOn(this,Ui.Navy); sidebar.Dock=DockStyle.Left; sidebar.Width=U(302);
            sidebar.Paint+=delegate(object sender, PaintEventArgs e) {
                Graphics g=e.Graphics;
                Ui.Box(g,new Rectangle(U(22),U(19),U(36),U(36)),U(10),Ui.Mint,Color.Transparent);
                DrawIcon(g,"swap",Ui.Navy,28,25,24);
                Ui.Write(g,"API Switch",brand,Color.White,new Rectangle(U(70),0,U(141),U(73)));
                Ui.Write(g,"v"+version,small,Ui.C("#93A8C3"),new Rectangle(U(206),0,sidebar.Width-U(224),U(76)),true);
                using(Pen p=new Pen(Ui.C("#2A3C53"))) {
                    g.DrawLine(p,U(19),U(73),sidebar.Width-U(15),U(73));
                    g.DrawLine(p,U(19),sidebar.Height-U(75),sidebar.Width-U(15),sidebar.Height-U(75));
                }
                Ui.Write(g,"线路",strong,Color.White,new Rectangle(U(22),U(130),U(54),U(35)));
            };
            searchFrame=new Surface {Fill=Ui.C("#20334B"),Stroke=Ui.C("#354A63"),Radius=U(8),BackColor=Ui.Navy};
            sidebar.Controls.Add(searchFrame);
            Search=new HintBox {Hint="搜索线路",AccessibleName="搜索线路",BorderStyle=BorderStyle.None,Font=Font,
                BackColor=searchFrame.Fill,ForeColor=Color.White};
            searchFrame.Controls.Add(Search);
            searchFrame.Paint+=delegate(object sender,PaintEventArgs e){
                DrawIcon(e.Graphics,"search",Ui.SideText,10,9,18);
            };
            searchFrame.Click+=delegate{ Search.Focus(); };
            Search.Enter+=delegate { searchFrame.Stroke=Ui.Mint; searchFrame.Invalidate(); };
            Search.Leave+=delegate { searchFrame.Stroke=Ui.C("#354A63"); searchFrame.Invalidate(); };
            count=Caption(sidebar,"",small,Ui.SideText);
            AddRoute=ButtonOn(sidebar,"新增","add","side");
            routes=new Routes {Font=Font,BoldFace=strong,SmallFace=small,ItemHeight=U(39),Indent=U(18)};
            sidebar.Controls.Add(routes);
            TestAll=ButtonOn(sidebar,"测试全部","pulse","bottom");
            Reload=ButtonOn(sidebar,"","reload","bottom");
            Reload.AccessibleName="刷新"; tips.SetToolTip(Reload,"刷新已保存的线路  F5");

            top=PanelOn(main,Ui.White);
            for(int i=0;i<2;i++){
                provider[i]=Caption(top,i==0?"Codex":"Claude Code",strong,Ui.Ink);
                active[i]=Caption(top,"正在读取…",small,Ui.Muted);
            }
            top.Paint+=delegate(object sender, PaintEventArgs e){
                int slot=(top.Width-U(146))/2;
                for(int i=0;i<2;i++) {
                    int x=U(26)+i*slot;
                    Ui.Box(e.Graphics,new Rectangle(x,U(18),U(36),U(36)),U(10),
                        Ui.C(i==0?"#E0F6F1":"#FFF0E7"),Color.Transparent);
                    Ui.Icon(e.Graphics,i==0?"codex":"claudecode",i==0?Ui.C("#00796E"):Ui.C("#C96642"),x+U(7),U(25),U(22));
                }
                using(Pen p=new Pen(Ui.Line))e.Graphics.DrawLine(p,0,top.Height-1,top.Width,top.Height-1);
            };
            Options=ButtonOn(top,"设置","tune","outline");

            scroll=PanelOn(main,Ui.Canvas); scroll.AutoScroll=true;
            page=PanelOn(scroll,Ui.Canvas);
            crumb=Caption(page,"",small,Ui.Muted);
            title=Caption(page,"",heading,Ui.Ink);
            current=Card();current.Radius=U(12);current.Fill=Ui.C("#DCF5EE");current.Stroke=Color.Transparent;
            current.Paint+=delegate(object sender, PaintEventArgs e){
                using(Brush b=new SolidBrush(Ui.Teal))e.Graphics.FillEllipse(b,U(10),U(9),U(7),U(7));
                Ui.Write(e.Graphics,badge,small,Ui.Teal,new Rectangle(U(23),0,current.Width-U(26),current.Height));
            };
            tips.SetToolTip(current,"匹配已写入的配置。运行中的客户端可能仍需重启。");
            More=ButtonOn(page,"更多","dots","outline");
            tips.SetToolTip(More,"线路操作与诊断");

            settings=Card();
            section=Caption(settings,"连接配置",metric,Ui.Ink);
            hint=Caption(settings,"本机加密",small,Ui.Muted);
            settings.Paint+=delegate(object sender,PaintEventArgs e){
                DrawIcon(e.Graphics,"tune",Ui.Teal,21,17,20);
                if(hint.Visible) Ui.Icon(e.Graphics,"lock",Ui.Muted,settings.Width-U(93),U(20),U(15));
            };
            App=new ComboBox {DropDownStyle=ComboBoxStyle.DropDownList};
            App.Items.AddRange(new object[]{"Codex","Claude Code"});
            Model=new ComboBox {DropDownStyle=ComboBoxStyle.DropDown};
            Relay=new HintBox(); BaseUrl=new HintBox(); Group=new HintBox();
            Secret=new HintBox {UseSystemPasswordChar=true};
            fields=new Field[]{MakeField("AI 工具",App),MakeField("中转站",Relay),MakeField("Base URL",BaseUrl),
                MakeField("分组 / 渠道",Group),MakeField("API Key",Secret),MakeField("模型",Model)};
            Eye=ButtonOn(fields[4].Frame,"","eye","plain");
            SetEye(false);
            tips.SetToolTip(Secret,"编辑已保存的分组时，留空会保留原 Key。");
            tips.SetToolTip(Model,"可从下拉列表选择，也可输入模型名称。");

            results=Card();
            report=Caption(results,"",metric,Ui.Ink);
            date=Caption(results,"",small,Ui.Muted);
            Test=ButtonOn(results,"测试","play","test");
            string[] columns={"连接状态","响应时间","额度估算","最新模型"};
            for(int i=0;i<4;i++) {
                names[i]=Caption(results,columns[i],small,Ui.Muted);
                values[i]=Caption(results,"—",metric,Ui.Ink);
            }
            results.Paint+=delegate(object sender,PaintEventArgs e){
                if(empty) { DrawEmpty(e.Graphics); return; }
                DrawIcon(e.Graphics,mode=="key"?"pulse":"server",Ui.Teal,21,17,20);
                if(mode!="key")return;
                using(Pen p=new Pen(Ui.Line)) {
                    for(int i=1;i<4;i++)e.Graphics.DrawLine(p,names[i].Left-U(16),U(65),names[i].Left-U(16),U(105));
                }
            };
            notes=new TextBox {Multiline=true,ReadOnly=true,BorderStyle=BorderStyle.None,BackColor=Ui.White,
                ForeColor=Ui.Muted,Font=Font,TabStop=false,ScrollBars=ScrollBars.None,AccessibleName="线路说明"};
            results.Controls.Add(notes);
            emptyTitle=Caption(results,"添加第一条线路",heading,Ui.Ink);
            emptyHelp=Caption(results,"新建中转站，填写接口地址和第一个 API Key。",Font,Ui.Muted);
            emptyTitle.TextAlign=emptyHelp.TextAlign=ContentAlignment.MiddleCenter;
            First=ButtonOn(results,"添加中转站","add","primary");

            footer=PanelOn(main,Ui.White);
            footer.Paint+=delegate(object sender,PaintEventArgs e){
                using(Pen p=new Pen(Ui.Line))e.Graphics.DrawLine(p,0,0,footer.Width,0);
            };
            Details=ButtonOn(footer,"详情","right","plain");
            Details.Visible=false;
            notice.Tick+=delegate { notice.Stop(); Status.Text=""; };
            Status=Caption(footer,"",small,Ui.Muted);
            Status.TextChanged+=delegate{tips.SetToolTip(Status,Status.Text);};
            CancelEdit=ButtonOn(footer,"取消","","outline");
            Save=ButtonOn(footer,"保存","","outline");
            UseKey=ButtonOn(footer,"切换线路","swap","primary");
            Restart=ButtonOn(footer,"重启并自检","reload","outline");
            tips.SetToolTip(Restart,"重启前会再次确认。不会重复写入客户端配置。");
            tips.SetToolTip(Save,"只保存到线路列表，不改动客户端配置");
            sidebar.SizeChanged+=delegate{ ArrangeSide(); };
            main.SizeChanged+=delegate{ ArrangeMain(); };
            SizeChanged+=delegate {
                if(ready && WindowState!=FormWindowState.Minimized && sidebar.Width>ClientSize.Width-U(534))
                    sidebar.Width=Math.Max(U(266),ClientSize.Width-U(534));
            };
            ready=true;
            ArrangeSide();
            ShowPage("none","","线路管理",false,true,true);
        }

        public void SetEye(bool visible) {
            Eye.Glyph=visible ? "hide" : "eye";
            Eye.AccessibleName=visible ? "隐藏" : "显示";
            tips.SetToolTip(Eye,Eye.AccessibleName+" API Key");
            Eye.Invalidate();
        }
        public void ShowNotice(string message,bool temporary,bool details) {
            notice.Stop();
            Status.Text=message;
            Details.Visible=details;
            if(temporary && !details && message.Length>0) notice.Start();
            ArrangeMain();
        }
        public void SetAction(bool edited,bool needsApply,string action,bool working,bool switching) {
            dirty=edited;pending=needsApply;busy=working;
            bool adding=mode=="new-key" || mode=="new-relay";
            bool canApply=adding || mode=="key";
            bool changed=dirty || adding;
            settings.Enabled=!busy;
            Search.Enabled=!busy && !dirty && !adding;
            AddRoute.Enabled=Reload.Enabled=TestAll.Enabled=First.Enabled=More.Enabled=!busy;
            routes.Enabled=!busy;
            Test.Enabled=!busy && !(mode=="relay" && dirty);
            tips.SetToolTip(Test,mode=="relay" && dirty ? "请先保存中转站更改" : "测试模型列表和连通性");
            Save.Visible=CancelEdit.Visible=changed;
            Save.Enabled=CancelEdit.Enabled=!busy;
            CancelEdit.Text=adding ? "取消" : "撤销";
            bool currentRoute=canApply && action==Restart.Text;
            Restart.Visible=currentRoute;
            Restart.Enabled=currentRoute && !busy;
            UseKey.Visible=canApply && !currentRoute;
            UseKey.Enabled=!busy && !currentRoute;
            UseKey.Text=switching ? "正在切换…" : action;
            tips.SetToolTip(UseKey,changed ? "保存分组并切换到这条线路，成功后可选择是否重启" : "写入客户端配置，成功后可选择是否重启");
            badge=dirty ? "未保存" : pending ? "待应用" : "当前配置";
            current.AccessibleName=badge;
            tips.SetToolTip(current,dirty ? "尚未保存，撤销可恢复原值" : pending ? "已保存，尚未写入客户端" : "与已写入的配置匹配，现有会话可能需要重启。");
            current.Invalidate();
            ArrangeMain();
        }
        public void SetTheme(bool dark) {
            Ui.SetTheme(dark);
            BackColor=main.BackColor=scroll.BackColor=page.BackColor=Ui.Canvas;
            ForeColor=Ui.Ink;
            top.BackColor=footer.BackColor=notes.BackColor=Ui.White;
            foreach(Surface surface in new Surface[]{settings,results,current}) {
                surface.BackColor=Ui.Canvas;surface.Fill=Ui.White;surface.Stroke=Ui.Line;
            }
            current.Fill=dark ? Ui.C("#194349") : Ui.C("#DCF5EE"); current.Stroke=Color.Transparent;
            foreach(Label l in new Label[]{crumb,date,hint,emptyHelp,Status,active[0],active[1]}) l.ForeColor=Ui.Muted;
            foreach(Label l in new Label[]{title,section,report,emptyTitle,provider[0],provider[1]}) l.ForeColor=Ui.Ink;
            foreach(Label l in names)l.ForeColor=Ui.Muted;
            foreach(Label l in values)l.ForeColor=Ui.Ink;
            foreach(Field f in fields) {
                f.Label.ForeColor=Ui.Muted; f.Frame.BackColor=Ui.White; f.Frame.Stroke=Ui.Line; f.Input.ForeColor=Ui.Ink;
            }
            foreach(ActionButton b in new ActionButton[]{Options,Test,First,Save,CancelEdit,Eye,UseKey,Details,Restart})b.BackColor=Ui.White;
            More.BackColor=Ui.Canvas;
            notes.ForeColor=Ui.Muted;
            TintReport();
            ArrangeMain();
            Invalidate(true);
        }
        private int reportHealth;
        private void TintReport() {
            values[0].ForeColor=reportHealth>0 ? Ui.Teal : reportHealth<0 ? Ui.Failure : Ui.Muted;
            notes.ForeColor=mode=="key" && reportHealth<0 ? Ui.Failure : Ui.Muted;
        }

        public void SetSummary(int index, string text, string model) {
            active[index].Text=text;
            provider[index].Text=index==0 ? "Codex" : "Claude Code";
            if(!String.IsNullOrEmpty(model)) provider[index].Text+="   ·   "+model;
            tips.SetToolTip(active[index],provider[index].Text+"\n已写入配置  "+text);
            tips.SetToolTip(provider[index],provider[index].Text+"\n已写入配置  "+text);
        }
        public void SetCount(int total,int visible) {
            count.Text=visible<total ? visible+" / "+total+" 个 Key" : total+" 个 Key";
            if(visible==0 && total>0) count.Text="无匹配";
        }
        public void SetCodex(bool codex) { isCodex=codex; ArrangeMain(); }
        public void ShowPage(string state,string path,string text,bool isCurrent,bool codex,bool isEmpty) {
            mode=state; isCodex=codex; matched=isCurrent; empty=isEmpty;
            crumb.Text=path; title.Text=text;
            tips.SetToolTip(title,text); tips.SetToolTip(crumb,path);
            bool edit=mode=="key" || mode=="relay", adding=mode=="new-key" || mode=="new-relay";
            dirty=pending=false;
            reportHealth=0;
            More.Visible=edit || mode=="tool";
            Save.Visible=CancelEdit.Visible=adding;
            UseKey.Visible=mode=="key" || adding;
            Save.Kind=mode=="relay" ? "primary" : "outline";
            Save.Invalidate();
            Test.Text=mode=="tool" || mode=="relay" ? "测试全部 Key" : "测试";
            Test.Visible=!empty && mode!="filter";
            settings.Visible=edit || adding;
            section.Text=mode=="relay" ? "中转站配置" : "连接配置";
            hint.Visible=mode!="relay";
            report.Text=mode=="key" ? "最近测试" : mode=="tool" ? "中转站列表" : mode=="relay" ? "分组列表" : mode=="filter" ? "搜索线路" : "填写提示";
            report.Visible=notes.Visible=!empty;
            First.Visible=emptyTitle.Visible=emptyHelp.Visible=empty;
            emptyTitle.Text=mode=="none" ? "添加第一条线路" : "为 "+text+" 添加线路";
            date.Text="";
            notes.Text="";
            for(int i=0;i<4;i++) names[i].Visible=values[i].Visible=mode=="key";
            Relay.ReadOnly=BaseUrl.ReadOnly=mode!="relay" && mode!="new-relay";
            ((HintBox)Relay).Hint=mode=="new-relay" ? "留空时根据网址自动命名" : "";
            ((HintBox)BaseUrl).Hint=mode=="new-relay" ? "https://api.example.com/v1" : "";
            ((HintBox)Group).Hint=mode=="new-key" ? "例如 工作、个人、备用" : "";
            ((HintBox)Secret).Hint=mode=="key" ? "已保存，留空保留原 Key" : "输入 API Key";
            scroll.AutoScrollPosition=Point.Empty;
            ArrangeMain();
            settings.Invalidate(); results.Invalidate();
        }
        public void ShowReport(string when,string state,int health,string time,string quota,string latest,string extra) {
            date.Text=when;
            string[] data={state,time,quota,latest};
            for(int i=0;i<4;i++){
                values[i].Text=String.IsNullOrEmpty(data[i]) ? "—" : data[i];
                tips.SetToolTip(values[i],data[i]);
            }
            reportHealth=health;
            SetNotes(extra);
        }
        public void SetNotes(string text) {
            notes.Text=text;
            TintReport();
            ArrangeMain();
        }

        private void DrawEmpty(Graphics g) {
            int x=results.Width/2, y=results.Height/2-U(64);
            using(Pen p=new Pen(Ui.C("#A9D9D4"),U(2)))g.DrawLine(p,x-U(91),y,x+U(91),y);
            for(int i=-1;i<=1;i++) {
                int half=U(i==0 ? 32 : 20), center=x+U(i*89);
                Ui.Box(g,new Rectangle(center-half,y-half,2*half,2*half),half/2,
                    i==0 ? Ui.Teal : Ui.C("#E3F6F2"),Color.Transparent);
                int size=U(i==0?36:22);
                Ui.Icon(g,i==0?"swap":i==-1?"server":"key",i==0?Ui.Navy:Ui.C("#00796E"),center-size/2,y-size/2,size);
            }
        }
        private void ArrangeSide() {
            if(!ready) return;
            int w=sidebar.Width, h=sidebar.Height;
            searchFrame.SetBounds(U(18),U(88),w-U(34),U(36));
            Search.SetBounds(U(36),(U(36)-Search.Height)/2,searchFrame.Width-U(48),Search.Height);
            count.SetBounds(U(58),U(130),w-U(171),U(35));
            AddRoute.SetBounds(w-U(100),U(133),U(84),U(31));
            routes.SetBounds(U(12),U(177),w-U(21),Math.Max(1,h-U(258)));
            TestAll.SetBounds(U(18),h-U(56),w-U(91),U(37));
            Reload.SetBounds(w-U(62),h-U(56),U(46),U(37));
            sidebar.Invalidate();
        }
        private bool FieldVisible(int i) {
            if(mode=="new-relay") return i!=5 || isCodex;
            if(mode=="relay") return i==1 || i==2;
            if(mode=="key" || mode=="new-key") return (i>=2 || (i==1 && mode=="new-key")) && (i!=5 || isCodex);
            return false;
        }
        private void ArrangeFields(int w,int step) {
            section.SetBounds(U(50),U(8),w-U(160),U(38));
            hint.SetBounds(w-U(73),U(8),U(64),U(38));
            int y=U(54);
            for(int i=0;i<fields.Length;i++) {
                Field f=fields[i];
                bool visible=FieldVisible(i);
                f.Label.Visible=f.Frame.Visible=visible;
                if(!visible) continue;
                int h=U(step-12);
                f.Label.SetBounds(U(24),y,U(98),h);
                f.Frame.SetBounds(U(127),y,w-U(151),h);
                bool locked=f.Input is TextBox && ((TextBox)f.Input).ReadOnly;
                f.Frame.Fill=f.Input.BackColor=locked ? Ui.Canvas : Ui.White;
                f.Input.ForeColor=locked ? Ui.Muted : Ui.Ink;
                int inset=U(f.Input is ComboBox ? 9:12);
                int extra= i==4 ? U(42):0;
                f.Input.SetBounds(inset,(h-f.Input.Height)/2,f.Frame.Width-2*inset-extra,f.Input.Height);
                if(i==4)Eye.SetBounds(f.Frame.Width-U(43),U(3),U(38),h-U(6));
                y+=U(step);
            }
        }
        private void ArrangeMain() {
            if(!ready || main.Width<U(390) || main.Height<U(280)) return;
            int w=main.Width,h=main.Height;
            int bar=U(72), foot=U(74);
            top.SetBounds(0,0,w,bar);
            int slot=(w-U(146))/2;
            for(int i=0;i<2;i++){
                int x=U(72)+i*slot;
                provider[i].SetBounds(x,U(13),slot-U(60),U(24));
                active[i].SetBounds(x,U(36),slot-U(60),U(21));
            }
            Options.SetBounds(w-U(114),U(18),U(88),U(36));
            top.Invalidate();
            footer.SetBounds(0,h-foot,w,foot);
            int right=w-U(26), left=U(26);
            bool adding=mode=="new-key" || mode=="new-relay";
            if(mode=="key" || adding){
                right-=U(151); UseKey.SetBounds(right,U(17),U(151),U(40));Restart.Bounds=UseKey.Bounds;right-=U(10);
            }
            if(dirty || adding){
                right-=U(80); Save.SetBounds(right,U(17),U(80),U(40));right-=U(10);
                right-=U(74); CancelEdit.SetBounds(right,U(17),U(74),U(40));right-=U(10);
            }
            if(Details.Visible) {right-=U(74);Details.SetBounds(right,U(18),U(72),U(38));}
            Status.SetBounds(left,0,Math.Max(0,right-left-U(6)),foot);
            int avail=h-foot-bar;
            int rows=0;
            for(int i=0;i<fields.Length;i++)if(FieldVisible(i))rows++;
            bool compact=h<U(675) || rows>4;
            int step=compact ? 46:52;
            int lead=U(compact ? 78:94);
            int cardH=rows>0 ? U(64)+rows*U(step) : 0;
            int gap=U(compact ? 12:16);
            int resultY=lead+(rows==0?0:cardH+gap);
            int minimum=U(empty ? 272 : mode=="key" ? 154 : mode=="tool" ? 200 : mode=="relay" ? 132:96);
            int full=Math.Max(avail,resultY+minimum+gap);
            int space=w-(full>avail ? SystemInformation.VerticalScrollBarWidth:0);
            int width=Math.Min(space-U(52),U(920));
            scroll.SetBounds(0,bar,w,avail);
            page.SetBounds((space-width)/2,scroll.AutoScrollPosition.Y,width,full);
            int offset=(lead-U(58))/2;
            crumb.SetBounds(1,offset,width-U(108),U(20));
            // A Label includes glyph overhang in its ellipsis calculation, unlike Ui.Write.
            int titleW=Math.Min(title.PreferredWidth+U(4),width-U(217));
            title.SetBounds(0,offset+U(20),titleW,U(38));
            current.Visible=matched || dirty || pending;
            current.SetBounds(titleW+U(4),offset+U(27),U(badge.Length==4?83:73),U(25));
            More.SetBounds(width-U(86),lead/2-U(14),U(86),U(36));
            settings.SetBounds(0,lead,width,cardH);
            ArrangeFields(width,step);
            int resultHeight=Math.Min(full-resultY-gap, U(mode=="key" ? 286:mode=="tool" || empty ? 620:340));
            results.SetBounds(0,resultY,width,resultHeight);
            report.SetBounds(U(50),U(8),U(103),U(38));
            date.SetBounds(U(147),U(8),width-U(292),U(38));
            int testW=U(mode=="tool" || mode=="relay" ? 140:86);
            Test.SetBounds(width-testW-U(22),U(12),testW,U(32));
            if(empty) {
                int mid=resultHeight/2;
                emptyTitle.SetBounds(0,mid-U(13),width,U(44));
                emptyHelp.SetBounds(0,mid+U(34),width,U(24));
                First.SetBounds((width-U(152))/2,mid+U(83),U(152),U(40));
            }
            int col=(width-U(48))*23/100;
            for(int i=0;i<4;i++){
                int size=i==3 ? width-U(48)-3*col : col-U(18);
                names[i].SetBounds(U(24)+i*col,U(59),size,U(21));
                values[i].SetBounds(U(24)+i*col,U(81),size,U(30));
            }
            int noteY=U(mode=="key" ? 120:56);
            notes.SetBounds(U(24),noteY,width-U(48),Math.Max(1,resultHeight-noteY-U(12)));
            int needed=TextRenderer.MeasureText(notes.Text,notes.Font,new Size(notes.Width,Int32.MaxValue),
                TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix | TextFormatFlags.TextBoxControl).Height;
            notes.ScrollBars=needed>notes.Height ? ScrollBars.Vertical:ScrollBars.None;
            results.Invalidate();
        }
        protected override void Dispose(bool disposing) {
            if(disposing && ready){
                ready=false;
                notice.Dispose(); tips.Dispose();
                heading.Dispose(); brand.Dispose(); strong.Dispose(); small.Dispose(); metric.Dispose(); Font.Dispose();
            }
            base.Dispose(disposing);
        }
    }
}

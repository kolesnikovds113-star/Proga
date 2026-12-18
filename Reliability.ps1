# Счётчик резервирующей надёжности — Windows PowerShell 5.1
param([switch]$SelfTest)
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Для запуска требуется Windows.' }
if ($PSVersionTable.PSEdition -eq 'Core') {
    $winPS = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $childArgs = @('-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',$PSCommandPath)
    if ($SelfTest) { $childArgs += '-SelfTest' }
    & $winPS @childArgs
    exit $LASTEXITCODE
}
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$source = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Globalization;
using System.Linq;
using System.IO;
using System.Windows.Forms;
namespace FriendlyReliability
{
    // Один элемент схемы: номер, координаты, угол поворота и вероятность P.
    public class Block
    {
        public int Id, X, Y, Angle;
        public double P;
        public Block(int id, int x, int y, double p)
        {
            Id = id;
            X = x;
            Y = y;
            P = p;
        }
        public Block Copy()
        {
            return new Block(Id, X, Y, P)
            {
                Angle = this.Angle
            };
        }
    }
    // Провод соединяет два контакта. Изгибы нужны только для отображения.
    public class Wire
    {
        public int A, B;
        public bool Straight;
        public List < PointF > Bends = new List < PointF >();
        public Wire(int a, int b)
        {
            A = a;
            B = b;
        }
        public Wire Copy()
        {
            return new Wire(A, B)
            {
                Straight = this.Straight, Bends = new List < PointF >(this.Bends)
            };
        }
    }
    // Соединительный узел для ветвления проводов.
    public class Junction
    {
        public int Id;
        public float X, Y;
        public bool Auto;
        public Junction(int id, float x, float y)
        {
            Id = id;
            X = x;
            Y = y;
        }
        public Junction Copy()
        {
            return new Junction(Id, X, Y)
            {
                Auto = this.Auto
            };
        }
    }
    // Структура схемы: элементы, провода и соединительные узлы.
    public class Scheme
    {
        public List < Block > Blocks = new List < Block >();
        public List < Wire > Wires = new List < Wire >();
        public List < Junction > Nodes = new List < Junction >();
        public int VertexCount
        {
            get
            {
                return Nodes.Count == 0 ? 16 : Math.Max(16, Nodes.Max(n => n.Id) + 1);
            }
        }
        public Junction AddNode(float x, float y)
        {
            int id = 16;
            while (Nodes.Any(n => n.Id == id)) id++;
            Junction n2 = new Junction(id, x, y);
            Nodes.Add(n2);
            return n2;
        }
        public bool WiresJoin(int a, int b)
        {
            HashSet < int > seen = new HashSet < int >();
            Queue < int > q = new Queue < int >();
            q.Enqueue(a);
            seen.Add(a);
            while (q.Count > 0)
            {
                int k = q.Dequeue();
                if (k == b) return true;
                foreach (Wire w in Wires)
                {
                    int next = w.A == k ? w.B : w.B == k ? w.A : - 1;
                    if (next >= 0 && seen.Add(next)) q.Enqueue(next);
                }
            }
            return false;
        }
        public Junction SplitWire(int index, float x, float y)
        {
            Wire w = Wires[index];
            Junction n = AddNode(x, y);
            Wires.RemoveAt(index);
            Wire a = new Wire(w.A, n.Id)
            {
                Straight = w.Straight
            };
            Wire b = new Wire(n.Id, w.B)
            {
                Straight = w.Straight
            };
            Wires.Insert(index, a);
            Wires.Insert(index + 1, b);
            return n;
        }
        // A terminal is not a branch point: move its wire fan-out to one ideal junction.
        public Junction PromoteBranch(int port, float x, float y)
        {
            List < Wire > incident = Wires.Where(w => w.A == port || w.B == port).ToList();
            if (port >= 16 || incident.Count < 2 || incident.Any(w => w.Straight || w.Bends.Count > 0)) return null;
            // Reuse a hub directly connected to this terminal, if present.
            Wire stem = incident.FirstOrDefault(w => w.Bends.Count == 0 && Nodes.Any(n => n.Id == (w.A == port ? w.B : w.A) && n.Auto));
            Junction hub = stem == null ? AddNode(x, y) : Nodes.First(n => n.Id == (stem.A == port ? stem.B : stem.A));
            if (stem == null) hub.Auto = true;
            foreach (Wire w in incident)
            {
                if (w == stem) continue;
                if (w.A == port) w.A = hub.Id;
                else w.B = hub.Id;
            }
            if (stem == null) AddWire(port, hub.Id);
            Wires.RemoveAll(w => w.A == w.B);
            return hub;
        }
        public void RemoveNode(int id)
        {
            Wires.RemoveAll(w => w.A == id || w.B == id);
            Nodes.RemoveAll(n => n.Id == id);
        }
        public Scheme Copy()
        {
            Scheme s = new Scheme();
            s.Blocks = Blocks.Select(b => b.Copy()).ToList();
            s.Wires = Wires.Select(w => w.Copy()).ToList();
            s.Nodes = Nodes.Select(n => n.Copy()).ToList();
            return s;
        }
        public static int L(int id)
        {
            return 2 * id;
        }
        public static int R(int id)
        {
            return 2 * id + 1;
        }
        public void AddWire(int a, int b)
        {
            if (a != b && !Wires.Any(w => (w.A == a && w.B == b) || (w.A == b && w.B == a))) Wires.Add(new Wire(a, b));
        }
        public static Scheme Example(int k, double p)
        {
            Scheme s = new Scheme();
            Action < int, int, int > add = (i, x, y) => s.Blocks.Add(new Block(i, x, y, p));
            Action < int, int > w = (a, b) => s.AddWire(a, b);
            if (k == 0)
            {
                add(1, 240, 240);
                add(2, 440, 240);
                add(3, 640, 240);
                w(0, L(1));
                w(R(1), L(2));
                w(R(2), L(3));
                w(R(3), 1);
            }
            if (k == 1)
            {
                add(1, 440, 100);
                add(2, 440, 240);
                add(3, 440, 380);
                for (int i = 1; i <= 3; i++)
                {
                    w(0, L(i));
                    w(R(i), 1);
                }
            }
            if (k == 2)
            {
                add(1, 200, 240);
                add(2, 440, 140);
                add(3, 440, 340);
                add(4, 680, 240);
                w(0, L(1));
                w(R(1), L(2));
                w(R(1), L(3));
                w(R(2), L(4));
                w(R(3), L(4));
                w(R(4), 1);
            }
            if (k == 3)
            {
                add(1, 260, 100);
                add(2, 620, 100);
                add(3, 260, 380);
                add(4, 620, 380);
                add(5, 440, 240);
                w(0, L(1));
                w(0, L(3));
                w(R(1), L(2));
                w(R(3), L(4));
                w(R(2), 1);
                w(R(4), 1);
                w(R(1), L(5));
                w(R(5), L(4));
            }
            if (k == 4)
            {
                for (int i = 1; i <= 7; i++)
                {
                    add(i, 440, 30 + 70 * (i - 1));
                    w(0, L(i));
                    w(R(i), 1);
                }
            }
            return s;
        }
    }
    // Сохранение схемы в файл и восстановление из файла.
    public static class SchemeFile
    {
        static string Num(double x)
        {
            return x.ToString("R", CultureInfo.InvariantCulture);
        }
        static double ReadNum(string text)
        {
            double x = double.Parse(text, NumberStyles.Float, CultureInfo.InvariantCulture);
            if (double.IsNaN(x) || double.IsInfinity(x)) throw new FormatException();
            return x;
        }
        static int Int(string text)
        {
            return int.Parse(text, CultureInfo.InvariantCulture);
        }
        public static string[] Encode(Scheme s)
        {
            List < string > lines = new List < string >
            {
                "Reliability7"
            };
            foreach (Block b in s.Blocks) lines.Add("B " + b.Id + " " + b.X + " " + b.Y + " " + b.Angle + " " + Num(b.P));
            foreach (Junction j in s.Nodes) lines.Add("N " + j.Id + " " + Num(j.X) + " " + Num(j.Y) + (j.Auto ? " A" : ""));
            foreach (Wire w in s.Wires)
            {
                string line = "W " + w.A + " " + w.B + " " + (w.Straight ? "1" : "0");
                foreach (PointF p in w.Bends) line += " " + Num(p.X) + " " + Num(p.Y);
                lines.Add(line);
            }
            return lines.ToArray();
        }
        public static Scheme Decode(string[] lines)
        {
            if (lines.Length == 0 || lines.Length > 4000 || lines[0] != "Reliability7") throw new FormatException("Неверный формат файла.");
            Scheme s = new Scheme();
            foreach (string line in lines.Skip(1))
            {
                if (string.IsNullOrWhiteSpace(line)) continue;
                string[] a = line.Split(new []
                {
                    ' '
                }, StringSplitOptions.RemoveEmptyEntries);
                if (a[0] == "B" && a.Length == 6)
                {
                    int id = Int(a[1]), x = Int(a[2]), y = Int(a[3]), angle = Int(a[4]);
                    double p = ReadNum(a[5]);
                    if (id < 1 || id > 7 || s.Blocks.Any(b => b.Id == id) || x < 0 || x > 880 || y < 0 || y > 480 || angle < 0 || angle >= 360 || angle % 45 != 0 || p < 0 || p > 1) throw new FormatException();
                    s.Blocks.Add(new Block(id, x, y, p)
                    {
                        Angle = angle
                    });
                } else if (a[0] == "N" && (a.Length == 4 || (a.Length == 5 && a[4] == "A")))
                {
                    int id = Int(a[1]);
                    double x = ReadNum(a[2]), y = ReadNum(a[3]);
                    if (id < 16 || id > 4096 || s.Nodes.Any(n => n.Id == id) || x < 0 || x > 880 || y < 0 || y > 480) throw new FormatException();
                    s.Nodes.Add(new Junction(id, (float) x, (float) y)
                    {
                        Auto = a.Length == 5
                    });
                } else if (a[0] == "W" && a.Length >= 4 && a.Length % 2 == 0)
                {
                    int x = Int(a[1]), y = Int(a[2]);
                    if (x == y || (a[3] != "0" && a[3] != "1")) throw new FormatException();
                    Wire w = new Wire(x, y)
                    {
                        Straight = a[3] == "1"
                    };
                    for (int i = 4; i < a.Length; i += 2)
                    {
                        double px = ReadNum(a[i]), py = ReadNum(a[i + 1]);
                        if (px < 0 || px > 880 || py < 0 || py > 480) throw new FormatException();
                        w.Bends.Add(new PointF((float) px, (float) py));
                    }
                    s.Wires.Add(w);
                } else throw new FormatException();
            }
            HashSet < int > ports = new HashSet < int >
            {
                0, 1
            };
            foreach (Block b in s.Blocks)
            {
                ports.Add(Scheme.L(b.Id));
                ports.Add(Scheme.R(b.Id));
            }
            foreach (Junction n in s.Nodes) ports.Add(n.Id);
            if (s.Wires.Any(w => !ports.Contains(w.A) || !ports.Contains(w.B))) throw new FormatException("Провод подключён к отсутствующему контакту.");
            return s;
        }
    }
    // Результат расчёта: вероятность работы P, отказа Q и рабочие состояния.
    public class Calculation
    {
        public double P, Q;
        public int Working, Total;
        public List < int > Minimal = new List < int >();
        public bool Path, Bypass;
    }
    // Расчёт надёжности по всем возможным состояниям элементов.
    public static class Engine
    {
        // Поиск представителя группы соединённых контактов.
        static int Find(int[] parent, int a)
        {
            while (parent[a] != a)
            {
                parent[a] = parent[parent[a]];
                a = parent[a];
            }
            return a;
        }
        // Объединение двух групп контактов.
        static void Join(int[] parent, int a, int b)
        {
            parent[Find(parent, a)] = Find(parent, b);
        }
        // Проверяем, связан ли вход (0) с выходом (1) в выбранном состоянии.
        public static bool Connected(Scheme s, int mask)
        {
            int[] parent = Enumerable.Range(0, s.VertexCount).ToArray();
            foreach (Wire w in s.Wires) Join(parent, w.A, w.B);
            for (int i = 0; i < s.Blocks.Count; i++) if ((mask & (1 << i)) != 0) Join(parent, Scheme.L(s.Blocks[i].Id), Scheme.R(s.Blocks[i].Id));
            return Find(parent, 0) == Find(parent, 1);
        }
        // Основной расчёт: перебираем 2^n состояний и суммируем вероятности рабочих.
        public static Calculation Calculate(Scheme s)
        {
            if (s.Blocks.Count > 7) throw new ArgumentException("Не более 7 элементов.");
            Calculation r = new Calculation();
            r.Total = 1 << s.Blocks.Count;
            r.Path = Connected(s, r.Total - 1);
            r.Bypass = Connected(s, 0);
            bool[] ok = new bool[r.Total];
            for (int mask = 0; mask < r.Total; mask++)
            {
                double prob = 1;
                for (int i = 0; i < s.Blocks.Count; i++)
                {
                    double p = s.Blocks[i].P;
                    prob *= ((mask & (1 << i)) != 0) ? p : 1 - p;
                }
                ok[mask] = Connected(s, mask);
                if (!ok[mask])
                {
                    r.Q += prob;
                    continue;
                }
                r.P += prob;
                r.Working++;
                bool minimal = true;
                for (int i = 0; i < s.Blocks.Count; i++) if ((mask & (1 << i)) != 0 && ok[mask ^ (1 << i)])
                {
                    minimal = false;
                    break;
                }
                if (minimal) r.Minimal.Add(mask);
            }
            r.P = Math.Min(1, Math.Max(0, r.P));
            r.Q = Math.Min(1, Math.Max(0, r.Q));
            return r;
        }
        static void Check(string name, double got, double expected)
        {
            if (Math.Abs(got - expected) > 1e-12) throw new Exception(name + ": " + got + " != " + expected);
            Console.WriteLine("OK: " + name + " = " + got.ToString("G15", CultureInfo.InvariantCulture));
        }
        // Контрольные примеры с заранее известными результатами.
        public static void SelfTest()
        {
            Check("series", Calculate(Scheme.Example(0, .9)).P, .729);
            Check("parallel", Calculate(Scheme.Example(1, .9)).P, .999);
            Check("mixed", Calculate(Scheme.Example(2, .9)).P, .8019);
            Check("bridge", Calculate(Scheme.Example(3, .9)).P, .97848);
            Check("seven parallel", Calculate(Scheme.Example(4, .9)).P, .9999999);
            Scheme s = new Scheme();
            Check("empty", Calculate(s).P, 0);
            s.Blocks.Add(new Block(7, 300, 200, .42));
            s.AddWire(0, Scheme.L(7));
            s.AddWire(Scheme.R(7), 1);
            Check("one", Calculate(s).P, .42);
            s.Blocks[0].P = 0;
            Check("zero", Calculate(s).P, 0);
            s.Blocks[0].P = 1;
            Check("one hundred", Calculate(s).P, 1);
            s.AddWire(0, 1);
            if (!Calculate(s).Bypass) throw new Exception("bypass not detected");
            Check("bypass", Calculate(s).P, 1);
            s = Scheme.Example(2, .9);
            s.Wires.RemoveAt(0);
            Check("disconnected", Calculate(s).P, 0);
            Scheme u = new Scheme();
            for (int i = 1; i <= 6; i++) u.Blocks.Add(new Block(i, 0, 0, i == 5 ? .5 : .9));
            for (int i = 1; i <= 3; i++)
            {
                u.AddWire(i == 1 ? 0 : Scheme.R(i - 1), Scheme.L(i));
                u.AddWire(Scheme.L(i), Scheme.L(i + 3));
                u.AddWire(Scheme.R(i), Scheme.R(i + 3));
            }
            u.AddWire(Scheme.R(3), 1);
            Check("three pairs", Calculate(u).P, .931095);
            u.Blocks[4].P = .9;
            Check("changed P", Calculate(u).P, .970299);
            u.Wires.RemoveAll(w => (w.A == Scheme.L(2) && w.B == Scheme.L(5)) || (w.A == Scheme.L(5) && w.B == Scheme.L(2)));
            Check("wire removed", Calculate(u).P, .88209);
            Scheme geometry = Scheme.Example(3, .9);
            geometry.Blocks[4].Angle = 90;
            geometry.Wires[0].Straight = true;
            geometry.Wires[1].Bends.Add(new PointF(100, 120));
            Check("rotated bridge", Calculate(geometry).P, .97848);
            Scheme copy = geometry.Copy();
            if (copy.Blocks[4].Angle != 90 || !copy.Wires[0].Straight || copy.Wires[1].Bends.Count != 1) throw new Exception("geometry copy failed");
            geometry.Wires[1].Bends.Clear();
            if (copy.Wires[1].Bends.Count != 1) throw new Exception("geometry copy aliases");
            Check("copied bridge", Calculate(copy).P, .97848);
            Scheme nodeTest = Scheme.Example(3, .9);
            double original = Calculate(nodeTest).P;
            Junction j = nodeTest.SplitWire(0, 100, 100);
            Check("split wire preserves reliability", Calculate(nodeTest).P, original);
            Junction j2 = nodeTest.AddNode(160, 150);
            nodeTest.AddWire(j.Id, j2.Id);
            Check("dangling junction", Calculate(nodeTest).P, original);
            if (!nodeTest.WiresJoin(0, j2.Id)) throw new Exception("junction connectivity");
            Scheme nc = nodeTest.Copy();
            j.X = 200;
            if (nc.Nodes[0].X != 100) throw new Exception("junction copy");
            nodeTest.RemoveNode(j2.Id);
            Check("removed dangling junction", Calculate(nodeTest).P, original);
            Check("junction copy reliability", Calculate(nc).P, original);
            Scheme star = new Scheme();
            for (int i = 1; i <= 3; i++) star.Blocks.Add(new Block(i, 0, 0, .9));
            Junction left = star.AddNode(100, 100), right = star.AddNode(300, 100);
            star.AddWire(0, left.Id);
            star.AddWire(right.Id, 1);
            for (int i = 1; i <= 3; i++)
            {
                star.AddWire(left.Id, Scheme.L(i));
                star.AddWire(Scheme.R(i), right.Id);
            }
            Check("parallel with two junctions", Calculate(star).P, .999);
            Scheme ins = Scheme.Example(0, .9);
            Wire iw = ins.Wires[1];
            ins.Wires.RemoveAt(1);
            ins.Blocks.Add(new Block(4, 0, 0, .8));
            ins.AddWire(iw.A, Scheme.L(4));
            ins.AddWire(Scheme.R(4), iw.B);
            Check("insert in series", Calculate(ins).P, .5832);
            if (Connected(ins, 14)) throw new Exception("series failure test");
            Scheme ds = Scheme.Example(1, .9);
            if (!Connected(ds, 1) || Connected(ds, 0)) throw new Exception("parallel failure test");
            Scheme restored = SchemeFile.Decode(SchemeFile.Encode(nc));
            Check("saved scheme round trip", Calculate(restored).P, original);
            if (restored.Nodes.Count != nc.Nodes.Count || restored.Blocks.Count != nc.Blocks.Count || restored.Wires.Count != nc.Wires.Count) throw new Exception("saved scheme geometry");
            Scheme reserve = new Scheme();
            reserve.Blocks.Add(new Block(1, 0, 0, .9));
            reserve.Blocks.Add(new Block(2, 0, 0, .9));
            reserve.AddWire(0, Scheme.L(1));
            reserve.AddWire(Scheme.R(1), 1);
            reserve.AddWire(Scheme.L(1), Scheme.L(2));
            reserve.AddWire(Scheme.R(1), Scheme.R(2));
            Check("quick parallel reserve", Calculate(reserve).P, .99);
            Console.WriteLine("All tests passed.");
        }
    }
    // Цвета, шрифты и оформление элементов интерфейса.
    public static class Style
    {
        public static Color Ink = Color.FromArgb(38, 48, 68), Muted = Color.FromArgb(94, 105, 124), Teal = Color.FromArgb(48, 105, 117), Pale = Color.FromArgb(226, 241, 241), Back = Color.FromArgb(235, 241, 244), Line = Color.FromArgb(208, 222, 228), Blue = Color.FromArgb(111, 82, 173);
        public static Font Font(float size, bool bold = false)
        {
            return new Font("Segoe UI", size, bold ? FontStyle.Bold : FontStyle.Regular);
        }
        public static Label Label(string t, float size = 10, bool bold = false)
        {
            return new Label
            {
                Text = t, Font = Font(size, bold), ForeColor = Ink, AutoSize = false, TextAlign = ContentAlignment.MiddleLeft, Margin = new Padding(0, 3, 0, 3)
            };
        }
        public static Button Button(string t, bool primary = false)
        {
            Button b = new Button
            {
                Text = t, Font = Font(10, true), FlatStyle = FlatStyle.Flat, BackColor = primary ? Teal : Color.White, ForeColor = primary ? Color.White : Ink, Cursor = Cursors.Hand, Height = 37, Margin = new Padding(0, 3, 0, 3), UseVisualStyleBackColor = false
            };
            b.FlatAppearance.BorderColor = primary ? Teal : Line;
            b.FlatAppearance.MouseOverBackColor = primary ? Color.FromArgb(36, 85, 95) : Pale;
            return b;
        }
    }
    // Рабочее поле: отображение схемы и управление мышью.
    public class Board : Control
    {
        public Scheme S = new Scheme();
        public int Selected = - 1, SelectedWire = - 1, SelectedNode = - 1, Pending = - 1;
        public double DefaultP = .9;
        public bool StraightNew = false;
        public bool Demo = false;
        public HashSet < int > Failed = new HashSet < int >();
        public Action DemoChanged;
        public Action BeforeChange, Changed, SelectionChanged;
        public Action < string > Hint;
        public Action < PointF > DropBlock;
        public Action < int, int, Point > ContextRequested;
        public Action < int > EditRequested;
        int moving = - 1;
        bool moved = false;
        PointF startMouse, mouse;
        int startX, startY;
        bool portDown;
        int downPort = - 1;
        int movingBend = - 1;
        bool bendMoved = false;
        int movingNode = - 1;
        bool nodeMoved = false;
        PointF nodeStart, nodeOrigin;
        List < int > movingRail = new List < int >();
        int hoverPort = - 1, hoverWire = - 1;
        PointF hoverPoint;
        int guideX = - 1, guideY = - 1;
        public Board()
        {
            DoubleBuffered = true;
            ResizeRedraw = true;
            BackColor = Color.White;
            AllowDrop = true;
            TabStop = true;
            SetStyle(ControlStyles.Selectable | ControlStyles.StandardDoubleClick, true);
        }
        float ScaleFactor
        {
            get
            {
                return Math.Max(.05f, Math.Min(ClientSize.Width / 880f, ClientSize.Height / 480f));
            }
        }
        PointF Offset
        {
            get
            {
                return new PointF((ClientSize.Width - 880 * ScaleFactor) / 2, (ClientSize.Height - 480 * ScaleFactor) / 2);
            }
        }
        PointF Logical(Point p)
        {
            PointF o = Offset;
            return new PointF((p.X - o.X) / ScaleFactor, (p.Y - o.Y) / ScaleFactor);
        }
        static PointF RotatePoint(float x, float y, int angle)
        {
            double a = angle * Math.PI / 180;
            return new PointF((float)(x * Math.Cos(a) - y * Math.Sin(a)), (float)(x * Math.Sin(a) + y * Math.Cos(a)));
        }
        public PointF Port(int n)
        {
            if (n >= 16)
            {
                Junction j = S.Nodes.FirstOrDefault(k => k.Id == n);
                return j == null ? PointF.Empty : new PointF(j.X, j.Y);
            }
            if (n == 0) return new PointF(35, 240);
            if (n == 1) return new PointF(845, 240);
            Block b = S.Blocks.FirstOrDefault(x => x.Id == n / 2);
            if (b == null) return PointF.Empty;
            PointF d = RotatePoint(n % 2 == 0 ? - 55 : 55, 0, b.Angle);
            return new PointF(b.X + d.X, b.Y + d.Y);
        }
        PointF Stub(int n)
        {
            PointF p = Port(n);
            if (n >= 16) return p;
            if (n == 0) return new PointF(p.X + 12, p.Y);
            if (n == 1) return new PointF(p.X - 12, p.Y);
            Block b = S.Blocks.First(x => x.Id == n / 2);
            PointF d = RotatePoint(n % 2 == 0 ? - 12 : 12, 0, b.Angle);
            return new PointF(p.X + d.X, p.Y + d.Y);
        }
        IEnumerable < int > Ports()
        {
            yield return 0;
            yield return 1;
            foreach (Block b in S.Blocks)
            {
                yield return Scheme.L(b.Id);
                yield return Scheme.R(b.Id);
            }
            foreach (Junction j in S.Nodes) yield return j.Id;
        }
        static float Distance(PointF a, PointF b)
        {
            float dx = a.X - b.X, dy = a.Y - b.Y;
            return (float) Math.Sqrt(dx * dx + dy * dy);
        }
        int NodeDegree(int id)
        {
            return S.Wires.Count(w => w.A == id || w.B == id);
        }
        bool IsElbow(int id)
        {
            return id >= 16 && NodeDegree(id) == 2;
        }
        int HitPort(PointF p)
        {
            int best = - 1;
            float d = Pending >= 0 ? 21 : 13;
            foreach (int n in Ports())
            {
                if (IsElbow(n) && Pending < 0 && SelectedNode != n) continue;
                float q = Distance(Port(n), p);
                if (q < d)
                {
                    best = n;
                    d = q;
                }
            }
            return best;
        }
        HashSet < int > WireNet(int start)
        {
            HashSet < int > net = new HashSet < int >
            {
                start
            };
            Queue < int > queue = new Queue < int >();
            queue.Enqueue(start);
            while (queue.Count > 0)
            {
                int k = queue.Dequeue();
                foreach (Wire w in S.Wires)
                {
                    int next = w.A == k ? w.B : w.B == k ? w.A : - 1;
                    if (next >= 0 && net.Add(next)) queue.Enqueue(next);
                }
            }
            return net;
        }
        // A straight vertical rail can be moved as a unit, never as individual corners.
        List < int > RailFor(int id)
        {
            HashSet < int > net = WireNet(id);
            int[] ends;
            List < Junction > nodes;
            float rail;
            if (!RailInfo(net, out ends, out nodes, out rail) || nodes.Any(n => Math.Abs(n.X - nodes[0].X) > .01f)) return new List < int >();
            return nodes.Select(n => n.Id).ToList();
        }
        bool RailPositionOK(HashSet < int > net, int[] ends, float x, float[] ys)
        {
            if (x < 20 || x > 860 || ys.Length == 0 || ys[0] < 20 || ys[ys.Length - 1] > 460) return false;
            if (ends.Any(n => (x - Port(n).X) * Direction(n).X < 16)) return false;
            if (S.Blocks.Any(b => SegmentHits(b, new PointF(x, ys[0]), new PointF(x, ys[ys.Length - 1])))) return false;
            // Every rail junction must also pass the stricter covered-node clearance test.
            if (ys.Any(y => S.Blocks.Any(b => NodeInBlock(b, new PointF(x, y))))) return false;
            if (ends.Any(n => S.Blocks.Any(b => SegmentHits(b, Port(n), new PointF(x, Port(n).Y))))) return false;
            return !Ports().Any(n => !net.Contains(n) && ((Math.Abs(Port(n).X - x) < 14 && Port(n).Y >= ys[0] - 10 && Port(n).Y <= ys[ys.Length - 1] + 10) || ends.Any(e => SegmentDistance(Port(n), Port(e), new PointF(x, Port(e).Y)) < 12)));
        }
        bool MoveRail(float requested)
        {
            if (movingRail.Count < 1) return false;
            HashSet < int > net = WireNet(movingRail[0]);
            int[] ends = net.Where(n => n < 16).ToArray();
            if (ends.Length < 2) return false;
            float lo = 20, hi = 860;
            foreach (int n in ends)
            {
                if (Direction(n).X > 0) lo = Math.Max(lo, Port(n).X + 16);
                else hi = Math.Min(hi, Port(n).X - 16);
            }
            if (lo > hi) return false;
            float x = Math.Max(lo, Math.Min(hi, requested));
            float[] ys = ends.Select(n => Port(n).Y).Distinct().OrderBy(y => y).ToArray();
            if (!RailPositionOK(net, ends, x, ys)) return false;
            if (S.Nodes.Where(n => movingRail.Contains(n.Id)).All(n => Math.Abs(n.X - x) < .01f)) return false;
            if (!nodeMoved)
            {
                if (BeforeChange != null) BeforeChange();
                nodeMoved = true;
            }
            foreach (Junction j in S.Nodes.Where(n => movingRail.Contains(n.Id)))
            {
                j.X = x;
                j.Auto = false;
            }
            return true;
        }
        public PointF WireMiddle(int index, out int angle)
        {
            PointF[] q = Route(S.Wires[index]);
            float best = - 1;
            PointF mid = q[0];
            angle = 0;
            for (int i = 1; i < q.Length; i++)
            {
                float d = Distance(q[i - 1], q[i]);
                if (d > best)
                {
                    best = d;
                    mid = new PointF((q[i].X + q[i - 1].X) / 2, (q[i].Y + q[i - 1].Y) / 2);
                    angle = ((int) Math.Round(Math.Atan2(q[i].Y - q[i - 1].Y, q[i].X - q[i - 1].X) * 4 / Math.PI) * 45 + 360) % 360;
                }
            }
            return mid;
        }
        public int ReserveAnchor(int port)
        {
            Wire w = S.Wires.FirstOrDefault(q => (q.A == port || q.B == port) && !q.Straight && q.Bends.Count == 0 && S.Nodes.Any(n => n.Id == (q.A == port ? q.B : q.A)));
            return w == null ? port : w.A == port ? w.B : w.A;
        }
        public bool PortHasWire(int id)
        {
            return S.Wires.Any(w => w.A == id || w.B == id);
        }
        public void ClearSelection()
        {
            Cancel();
            Selected = - 1;
            SelectedWire = - 1;
            SelectedNode = - 1;
            NotifySelection();
        }
        static bool HitBlock(Block b, PointF p)
        {
            PointF q = RotatePoint(p.X - b.X, p.Y - b.Y, - b.Angle);
            return Math.Abs(q.X) <= 45 && Math.Abs(q.Y) <= 25;
        }
        // Separating-axis test on the actual rotated bodies, not their surrounding boxes.
        static bool BodiesTouch(int x, int y, int angle, Block b)
        {
            PointF ax = RotatePoint(1, 0, angle), ay = RotatePoint(0, 1, angle), bx = RotatePoint(1, 0, b.Angle), by = RotatePoint(0, 1, b.Angle);
            PointF d = new PointF(b.X - x, b.Y - y);
            foreach (PointF axis in new []
            {
                ax, ay, bx, by
            })
            {
                float r = 47 * Math.Abs(Dot(ax, axis)) + 27 * Math.Abs(Dot(ay, axis)) + 47 * Math.Abs(Dot(bx, axis)) + 27 * Math.Abs(Dot(by, axis));
                if (Math.Abs(Dot(d, axis)) >= r - .001f) return false;
            }
            return true;
        }
        static bool BodiesOverlap(Scheme s, int x, int y, int except, int angle)
        {
            return s.Blocks.Any(b => b.Id != except && BodiesTouch(x, y, angle, b));
        }
        static bool NodeInBlock(Block b, PointF p)
        {
            PointF q = RotatePoint(p.X - b.X, p.Y - b.Y, - b.Angle);
            return Math.Abs(q.X) <= 50 && Math.Abs(q.Y) <= 30;
        }
        bool NodeObstructed(Junction j)
        {
            PointF p = new PointF(j.X, j.Y);
            return S.Blocks.Any(b => NodeInBlock(b, p)) || Ports().Any(n => n < 16 && Distance(Port(n), p) < 10);
        }
        // A wire's geometry is never a barrier to moving a block. Rehome covered nodes
        // without changing their IDs, connected endpoints, or the user's probabilities.
        void RelocateCoveredNodes()
        {
            foreach (Junction j in S.Nodes.ToArray())
            {
                if (!NodeObstructed(j)) continue;
                PointF origin = new PointF(j.X, j.Y), best = origin;
                float score = float.MaxValue;
                for (int yy = 20; yy <= 460; yy += 10) for (int xx = 20; xx <= 860; xx += 10)
                {
                    PointF candidate = new PointF(xx, yy);
                    float d = Distance(origin, candidate);
                    if (d >= score || !HubFree(candidate, j.Id)) continue;
                    best = candidate;
                    score = d;
                }
                if (score == float.MaxValue) continue;
                // Release a manually pinned rail as a unit only if a block now covers it.
                List < int > rail = RailFor(j.Id);
                foreach (Junction n in S.Nodes.Where(n => rail.Contains(n.Id))) n.Auto = true;
                j.X = best.X;
                j.Y = best.Y;
                j.Auto = true;
            }
        }
        Point DragPosition(Block b, float rawX, float rawY, bool free)
        {
            RectangleF ext = BlockGeometryBounds(0, 0, b.Angle);
            int x = Math.Max((int) Math.Ceiling(45 - ext.Left), Math.Min((int) Math.Floor(835 - ext.Right), (int) Math.Round(rawX)));
            int y = Math.Max((int) Math.Ceiling(5 - ext.Top), Math.Min((int) Math.Floor(475 - ext.Bottom), (int) Math.Round(rawY)));
            guideX = guideY = - 1;
            if (!free)
            {
                Block ax = S.Blocks.Where(k => k.Id != b.Id && Math.Abs(k.X - x) <= 6).OrderBy(k => Math.Abs(k.X - x)).FirstOrDefault();
                Block ay = S.Blocks.Where(k => k.Id != b.Id && Math.Abs(k.Y - y) <= 6).OrderBy(k => Math.Abs(k.Y - y)).FirstOrDefault();
                int sx = ax == null ? x : ax.X, sy = ay == null ? y : ay.Y;
                // The input/output centre line is a natural alignment guide too.
                bool centreGuide = Math.Abs(y - 240) <= 6 && (ay == null || Math.Abs(y - 240) < Math.Abs(y - ay.Y));
                if (centreGuide) sy = 240;
                if (Inside(sx, sy, b.Angle) && !BodiesOverlap(S, sx, sy, b.Id, b.Angle))
                {
                    if (ax != null) guideX = sx;
                    if (ay != null || centreGuide) guideY = sy;
                    return new Point(sx, sy);
                }
            }
            return new Point(x, y);
        }
        static RectangleF BlockGeometryBounds(int x, int y, int angle)
        {
            PointF d = RotatePoint(1, 0, angle);
            float w = 55 * Math.Abs(d.X) + 25 * Math.Abs(d.Y) + 5, h = 55 * Math.Abs(d.Y) + 25 * Math.Abs(d.X) + 5;
            return new RectangleF(x - w, y - h, 2 * w, 2 * h);
        }
        static PointF Unit(PointF p)
        {
            float len = Distance(PointF.Empty, p);
            return len < .001f ? PointF.Empty : new PointF(p.X / len, p.Y / len);
        }
        static PointF Minus(PointF a, PointF b)
        {
            return new PointF(a.X - b.X, a.Y - b.Y);
        }
        static PointF Plus(PointF a, PointF b, float k)
        {
            return new PointF(a.X + b.X * k, a.Y + b.Y * k);
        }
        static float Dot(PointF a, PointF b)
        {
            return a.X * b.X + a.Y * b.Y;
        }
        static float Cross(PointF a, PointF b)
        {
            return a.X * b.Y - a.Y * b.X;
        }
        PointF Direction(int port)
        {
            return Unit(Minus(Stub(port), Port(port)));
        }
        // Exact intersection of two outward rays. Helps diagonal and vertical terminals meet cleanly.
        static bool RayMeet(PointF a, PointF da, PointF b, PointF db, out PointF p)
        {
            p = PointF.Empty;
            float cross = Cross(da, db);
            if (Math.Abs(cross) < .001f) return false;
            PointF delta = Minus(b, a);
            float t = Cross(delta, db) / cross, u = Cross(delta, da) / cross;
            if (t < 0 || u < 0) return false;
            p = Plus(a, da, t);
            return true;
        }
        static bool ClipAxis(float a, float d, float limit, ref float lo, ref float hi)
        {
            if (Math.Abs(d) < .0001f) return Math.Abs(a) <= limit;
            float u = ( - limit - a) / d, v = (limit - a) / d;
            if (u > v)
            {
                float tmp = u;
                u = v;
                v = tmp;
            }
            lo = Math.Max(lo, u);
            hi = Math.Min(hi, v);
            return lo <= hi;
        }
        static bool SegmentHits(Block block, PointF a, PointF b)
        {
            PointF x = RotatePoint(a.X - block.X, a.Y - block.Y, - block.Angle), y = RotatePoint(b.X - block.X, b.Y - block.Y, - block.Angle);
            float lo = 0, hi = 1;
            return ClipAxis(x.X, y.X - x.X, 48, ref lo, ref hi) && ClipAxis(x.Y, y.Y - x.Y, 28, ref lo, ref hi);
        }
        float SegmentCost(PointF a, PointF b)
        {
            float cost = Distance(a, b);
            foreach (Block block in S.Blocks) if (SegmentHits(block, a, b)) cost += 4000;
            return cost;
        }
        static PointF[] CleanPath(IEnumerable < PointF > path)
        {
            List < PointF > clean = new List < PointF >();
            foreach (PointF p in path)
            {
                if (clean.Count > 0 && Distance(clean[clean.Count - 1], p) < .05f) continue;
                while (clean.Count >= 2)
                {
                    PointF a = Minus(clean[clean.Count - 1], clean[clean.Count - 2]), b = Minus(p, clean[clean.Count - 1]);
                    if (Math.Abs(Cross(Unit(a), Unit(b))) > .001f || Dot(a, b) < 0) break;
                    clean.RemoveAt(clean.Count - 1);
                }
                clean.Add(p);
            }
            if (clean.Count == 1) clean.Add(clean[0]);
            return clean.ToArray();
        }
        float PathCost(PointF[] path, PointF startDir, PointF endDir)
        {
            float cost = 12 * Math.Max(0, path.Length - 2);
            for (int i = 1; i < path.Length; i++) cost += SegmentCost(path[i - 1], path[i]);
            if (startDir != PointF.Empty) cost += 75 * (1 - Dot(startDir, Unit(Minus(path[1], path[0]))));
            if (endDir != PointF.Empty) cost += 75 * (1 - Dot(endDir, Unit(Minus(path[path.Length - 2], path[path.Length - 1]))));
            return cost;
        }
        static bool EndDirectionsOK(PointF[] path, PointF start, PointF end)
        {
            if (path.Length < 2) return false;
            return (start == PointF.Empty || Dot(start, Unit(Minus(path[1], path[0]))) > .999f) && (end == PointF.Empty || Dot(end, Unit(Minus(path[path.Length - 2], path[path.Length - 1]))) > .999f);
        }
        static bool OrthogonalPath(PointF[] path)
        {
            for (int i = 1; i < path.Length; i++) if (Math.Abs(path[i].X - path[i - 1].X) > .01f && Math.Abs(path[i].Y - path[i - 1].Y) > .01f) return false;
            return true;
        }
        bool AxisAligned(int port)
        {
            PointF d = Direction(port);
            return port >= 16 || Math.Abs(d.X) > .999f || Math.Abs(d.Y) > .999f;
        }
        bool OrthogonalNet(int start)
        {
            return WireNet(start).Where(n => n < 16).All(n => AxisAligned(n));
        }
        // Use the very same route for the cursor preview and the final automatic wire.
        PointF[] PreviewRoute(int from, PointF target)
        {
            PointF a = Port(from), stub = Stub(from);
            if (StraightNew || !AxisAligned(from) || (hoverPort >= 0 && !AxisAligned(hoverPort))) return new []
            {
                a, target
            };
            if (hoverPort >= 0 && hoverPort != from) return SmartRoute(from, hoverPort, AxisAligned(from) && AxisAligned(hoverPort));
            if (from >= 16 && !OrthogonalNet(from)) return new []
            {
                a, target
            };
            PointF[] one = CleanPath(new []
            {
                a, stub, new PointF(target.X, stub.Y), target
            });
            PointF[] two = CleanPath(new []
            {
                a, stub, new PointF(stub.X, target.Y), target
            });
            return PathCost(one, Direction(from), PointF.Empty) <= PathCost(two, Direction(from), PointF.Empty) ? one : two;
        }
        PointF[] SmartRoute(int from, int to, bool orthogonal = false)
        {
            PointF a = Port(from), b = Port(to), da = Direction(from), db = Direction(to);
            List < PointF[] > options = new List < PointF[] >();
            options.Add(new []
            {
                a, b
            });
            PointF sa = Stub(from), sb = Stub(to);
            options.Add(new []
            {
                a, sa, sb, b
            });
            // Meet on a horizontal, vertical, or diagonal line from the opposite end.
            PointF[] directions =
            {
                new PointF(1, 0), new PointF( - 1, 0), new PointF(0, 1), new PointF(0, - 1), Unit(new PointF(1, 1)), Unit(new PointF( - 1, 1)), Unit(new PointF(1, - 1)), Unit(new PointF( - 1, - 1))
            };
            PointF meet;
            if (da != PointF.Empty && db != PointF.Empty && RayMeet(a, da, b, db, out meet) && Distance(a, meet) >= 10 && Distance(b, meet) >= 10) options.Add(new []
            {
                a, meet, b
            });
            foreach (PointF d in directions)
            {
                if (da != PointF.Empty && RayMeet(a, da, sb, d, out meet) && Distance(a, meet) >= 10) options.Add(new []
                {
                    a, meet, sb, b
                });
                if (db != PointF.Empty && RayMeet(b, db, sa, d, out meet) && Distance(b, meet) >= 10) options.Add(new []
                {
                    a, sa, meet, b
                });
            }
            options.Add(new []
            {
                a, sa, new PointF(sb.X, sa.Y), sb, b
            });
            options.Add(new []
            {
                a, sa, new PointF(sa.X, sb.Y), sb, b
            });
            float mx = (sa.X + sb.X) / 2, my = (sa.Y + sb.Y) / 2;
            options.Add(new []
            {
                a, sa, new PointF(mx, sa.Y), new PointF(mx, sb.Y), sb, b
            });
            options.Add(new []
            {
                a, sa, new PointF(sa.X, my), new PointF(sb.X, my), sb, b
            });
            PointF[] best = null;
            float score = float.MaxValue;
            foreach (PointF[] option in options)
            {
                if (option.Any(p => p.X < 10 || p.X > 870 || p.Y < 5 || p.Y > 475)) continue;
                PointF[] q = CleanPath(option);
                if (orthogonal && (!OrthogonalPath(q) || !EndDirectionsOK(q, da, db))) continue;
                float c = PathCost(q, da, db);
                if (c < score)
                {
                    score = c;
                    best = q;
                }
            }
            if (score >= 4000)
            {
                // Try obstacle-side lanes only if the simple route intersects a block.
                foreach (Block block in S.Blocks)
                {
                    RectangleF r = BlockGeometryBounds(block.X, block.Y, block.Angle);
                    foreach (float yy in new []
                    {
                        r.Top - 12, r.Bottom + 12
                    })
                    {
                        if (yy < 10 || yy > 470) continue;
                        PointF[] q = CleanPath(new []
                        {
                            a, sa, new PointF(sa.X, yy), new PointF(sb.X, yy), sb, b
                        });
                        if (orthogonal && (!OrthogonalPath(q) || !EndDirectionsOK(q, da, db))) continue;
                        float c = PathCost(q, da, db);
                        if (c < score)
                        {
                            score = c;
                            best = q;
                        }
                    }
                    foreach (float xx in new []
                    {
                        r.Left - 12, r.Right + 12
                    })
                    {
                        if (xx < 10 || xx > 870) continue;
                        PointF[] q = CleanPath(new []
                        {
                            a, sa, new PointF(xx, sa.Y), new PointF(xx, sb.Y), sb, b
                        });
                        if (orthogonal && (!OrthogonalPath(q) || !EndDirectionsOK(q, da, db))) continue;
                        float c = PathCost(q, da, db);
                        if (c < score)
                        {
                            score = c;
                            best = q;
                        }
                    }
                }
            }
            return best ?? (orthogonal ? CleanPath(new []
            {
                a, sa, new PointF(sb.X, sa.Y), sb, b
            }) : new []
            {
                a, b
            });
        }
        float HubCost(PointF p, int[] ends)
        {
            float score = 0;
            foreach (int e in ends)
            {
                PointF a = Port(e), delta = Minus(p, a), dir = Direction(e);
                float len = Distance(a, p);
                score += len;
                if (dir != PointF.Empty)
                {
                    float alignment = Dot(dir, Unit(delta));
                    score += 125 * (1 - alignment);
                    if (len < 30) score += (30 - len) * 10;
                    if (alignment < 0) score += 250;
                }
                foreach (Block block in S.Blocks) if (SegmentHits(block, a, p)) score += 1200;
            }
            return score;
        }
        bool HubFree(PointF p, int id)
        {
            if (!FreeNodePosition(p, id)) return false;
            return !S.Blocks.Any(b =>
            {
                PointF q = RotatePoint(p.X - b.X, p.Y - b.Y, - b.Angle);
                return Math.Abs(q.X) < 55 && Math.Abs(q.Y) < 35;
            });
        }
        void PlaceHub(Junction j)
        {
            int[] ends = S.Wires.Where(w => w.A == j.Id || w.B == j.Id).Select(w => w.A == j.Id ? w.B : w.A).Distinct().ToArray();
            if (ends.Length < 3) return;
            PointF[] ports = ends.Select(e => Port(e)).ToArray();
            PointF best = new PointF(j.X, j.Y);
            float score = HubFree(best, j.Id) ? HubCost(best, ends) : float.MaxValue;
            Action < PointF > consider = p =>
            {
                if (!HubFree(p, j.Id)) return;
                float c = HubCost(p, ends);
                if (c < score - .01f)
                {
                    score = c;
                    best = p;
                }
            };
            // Grid positions and exact ray intersections. Do not move the blocks themselves.
            int xmin = Math.Max(20, (int) Math.Floor((ports.Min(p => p.X) - 85) / 10) * 10), xmax = Math.Min(860, (int) Math.Ceiling((ports.Max(p => p.X) + 85) / 10) * 10), ymin = Math.Max(20, (int) Math.Floor((ports.Min(p => p.Y) - 85) / 10) * 10), ymax = Math.Min(460, (int) Math.Ceiling((ports.Max(p => p.Y) + 85) / 10) * 10);
            for (int x = xmin; x <= xmax; x += 10) for (int y = ymin; y <= ymax; y += 10) consider(new PointF(x, y));
            for (int i = 0; i < ends.Length; i++)
            {
                PointF a = ports[i], dir = Direction(ends[i]);
                if (dir != PointF.Empty) for (int t = 30; t <= 150; t += 10) consider(Plus(a, dir, t));
                for (int k = i + 1; k < ends.Length; k++)
                {
                    PointF meet;
                    if (RayMeet(a, dir, ports[k], Direction(ends[k]), out meet)) consider(meet);
                }
            }
            if (score < float.MaxValue)
            {
                j.X = best.X;
                j.Y = best.Y;
            }
        }
        // Standard horizontal banks use one shared vertical rail per electrical net.
        // Only automatic, unedited trees are eligible; custom bends and pinned nodes are preserved.
        // Find a feasible shared rail without changing any wire or terminal.
        bool RailInfo(HashSet < int > net, out int[] ends, out List < Junction > nodes, out float rail, bool preferBank = false)
        {
            ends = net.Where(n => n < 16).OrderBy(n => n).ToArray();
            nodes = S.Nodes.Where(n => net.Contains(n.Id)).OrderBy(n => n.Y).ThenBy(n => n.Id).ToList();
            rail = 0;
            if (ends.Length < 3 || nodes.Count == 0 || ends.Any(n => Math.Abs(Direction(n).X) < .999f)) return false;
            if (S.Wires.Where(w => net.Contains(w.A)).Any(w => w.Straight || w.Bends.Count > 0)) return false;
            if (S.Wires.Count(w => net.Contains(w.A)) != net.Count - 1 || nodes.Any(n => NodeDegree(n.Id) < 2)) return false;
            int[] ep = ends;
            var banks = ep.Where(n => n >= 2).GroupBy(n => (int) Math.Round(Direction(n).X)).Where(g => g.Count() >= 2 && g.Select(n => Port(n).Y).Distinct().Count() >= 2).OrderByDescending(g => g.Count()).ToArray();
            if (banks.Length == 0) return false;
            List < Junction > fixedNodes = nodes.Where(n => !n.Auto).ToList();
            if (fixedNodes.Count > 0 && nodes.Any(n => Math.Abs(n.X - fixedNodes[0].X) > .01f)) return false;
            float lo = 20, hi = 860;
            foreach (int n in ep)
            {
                if (Direction(n).X > 0) lo = Math.Max(lo, Port(n).X + 16);
                else hi = Math.Min(hi, Port(n).X - 16);
            }
            if (lo > hi) return false;
            float[] ys = ep.Select(n => Port(n).Y).Distinct().OrderBy(y => y).ToArray();
            float firstX = nodes[0].X;
            bool aligned = nodes.All(n => Math.Abs(n.X - firstX) < .01f);
            var bank = banks[0];
            float edge = bank.Key < 0 ? bank.Min(n => Port(n).X) : bank.Max(n => Port(n).X);
            float preferred = aligned && (!preferBank || fixedNodes.Count > 0) ? firstX : edge + bank.Key * 30;
            preferred = Math.Max(lo, Math.Min(hi, preferred));
            List < float > candidates = new List < float >
            {
                preferred, lo, hi
            };
            for (float x = (float) Math.Ceiling(lo / 5) * 5; x <= hi; x += 5) candidates.Add(x);
            foreach (float x in candidates.Distinct().OrderBy(x => Math.Abs(x - preferred)))
            {
                if (RailPositionOK(net, ep, x, ys))
                {
                    rail = x;
                    return true;
                }
            }
            return false;
        }
        IEnumerable < HashSet < int >> Nets()
        {
            HashSet < int > seen = new HashSet < int >();
            foreach (int n in Ports().ToArray())
            {
                if (seen.Contains(n)) continue;
                HashSet < int > net = WireNet(n);
                seen.UnionWith(net);
                yield return net;
            }
        }
        HashSet < int > LayoutParallelRails()
        {
            HashSet < int > placed = new HashSet < int >();
            foreach (HashSet < int > net in Nets())
            {
                int[] ends;
                List < Junction > nodes;
                float rail;
                if (!RailInfo(net, out ends, out nodes, out rail)) continue;
                // Only coordinates change here. Never rebuild a wire list during movement.
                foreach (Junction j in nodes)
                {
                    j.X = rail;
                    placed.Add(j.Id);
                }
                foreach (Junction j in nodes)
                {
                    if (!j.Auto) continue;
                    int[] direct = S.Wires.Where(w => w.A == j.Id || w.B == j.Id).Select(w => w.A == j.Id ? w.B : w.A).Where(n => n < 16).ToArray();
                    if (direct.Length > 0) j.Y = direct.Select(n => Port(n).Y).OrderBy(y => Math.Abs(y - j.Y)).First();
                }
            }
            return placed;
        }
        // Called only for an intentional connection edit. Outer corners are bends,
        // not electrical junctions. Rebuild only a plain automatic tree.
        void CompactRails(HashSet < int > touched)
        {
            foreach (HashSet < int > net in Nets().ToArray())
            {
                if (touched != null && !net.Overlaps(touched)) continue;
                int[] ends;
                List < Junction > nodes;
                float rail;
                if (!RailInfo(net, out ends, out nodes, out rail, true)) continue;
                if (nodes.Any(n => !n.Auto)) continue;
                var rows = ends.GroupBy(n => Port(n).Y).OrderBy(g => g.Key).ToArray();
                List < float > branchRows = new List < float >();
                for (int i = 0; i < rows.Length; i++)
                {
                    int degree = rows[i].Count() + (i > 0 ? 1 : 0) + (i < rows.Length - 1 ? 1 : 0);
                    if (degree >= 3) branchRows.Add(rows[i].Key);
                }
                if (branchRows.Count == 0) continue;
                S.Wires.RemoveAll(w => net.Contains(w.A));
                S.Nodes.RemoveAll(j => net.Contains(j.Id));
                List < Junction > hubs = new List < Junction >();
                foreach (float y in branchRows)
                {
                    Junction j = S.AddNode(rail, y);
                    j.Auto = true;
                    hubs.Add(j);
                }
                for (int i = 1; i < hubs.Count; i++) S.AddWire(hubs[i - 1].Id, hubs[i].Id);
                foreach (int n in ends)
                {
                    Junction j = hubs.OrderBy(h => Math.Abs(h.Y - Port(n).Y)).First();
                    S.AddWire(n, j.Id);
                }
            }
        }
        public void CleanupAfterDelete()
        {
            bool repeat = true;
            while (repeat)
            {
                repeat = false;
                foreach (Junction j in S.Nodes.ToArray())
                {
                    List < Wire > incident = S.Wires.Where(w => w.A == j.Id || w.B == j.Id).ToList();
                    if (incident.Count <= 1)
                    {
                        S.RemoveNode(j.Id);
                        repeat = true;
                        break;
                    }
                    if (incident.Count == 2 && incident.All(w => !w.Straight && w.Bends.Count == 0))
                    {
                        int a = incident[0].A == j.Id ? incident[0].B : incident[0].A, b = incident[1].A == j.Id ? incident[1].B : incident[1].A;
                        S.RemoveNode(j.Id);
                        if (a != b && !S.WiresJoin(a, b)) S.AddWire(a, b);
                        repeat = true;
                        break;
                    }
                }
            }
            SmartLayout();
        }
        public void ConnectionLayout(params int[] changedPorts)
        {
            HashSet < int > touched = null;
            if (changedPorts.Length > 0)
            {
                touched = new HashSet < int >();
                foreach (int p in changedPorts) touched.UnionWith(WireNet(p));
            }
            foreach (int port in Ports().Where(n => n < 16).ToArray())
            {
                if ((touched != null && !touched.Contains(port)) || NodeDegree(port) < 2) continue;
                PointF p = Plus(Port(port), Direction(port), 35);
                S.PromoteBranch(port, p.X, p.Y);
            }
            CompactRails(touched);
            HashSet < int > rails = LayoutParallelRails();
            foreach (Junction j in S.Nodes.Where(n => n.Auto && !rails.Contains(n.Id) && (touched == null || WireNet(n.Id).Overlaps(touched))).ToArray()) PlaceHub(j);
            SmartLayout();
        }
        public void SmartLayout(bool all = false)
        {
            if (all) foreach (Junction j in S.Nodes) if (NodeDegree(j.Id) >= 3) j.Auto = true;
            HashSet < int > rails = LayoutParallelRails();
            foreach (Junction j in S.Nodes.Where(n => n.Auto && !rails.Contains(n.Id)).ToArray())
            {
                // Keep a valid junction stable. Reposition only when asked or obstructed.
                if (all || NodeObstructed(j)) PlaceHub(j);
            }
            RelocateCoveredNodes();
            if (SelectedNode >= 16 && (!S.Nodes.Any(n => n.Id == SelectedNode) || IsElbow(SelectedNode))) SelectedNode = - 1;
            SelectedWire = - 1;
            Invalidate();
        }
        static string Topology(Scheme s)
        {
            return string.Join(";", s.Wires.Select(w => Math.Min(w.A, w.B) + ":" + Math.Max(w.A, w.B)).OrderBy(x => x).ToArray());
        }
        static void SameConnectivity(Scheme a, Scheme b)
        {
            for (int mask = 0; mask <(1 << a.Blocks.Count); mask++) if (Engine.Connected(a, mask) != Engine.Connected(b, mask)) throw new Exception("connectivity changed");
        }
        // Проверки геометрии проводов и сохранения связности при редактировании.
        public static void GeometryTest()
        {
            using (Board board = new Board())
            {
                Scheme pair = new Scheme();
                pair.Blocks.Add(new Block(1, 440, 240, .9));
                pair.Blocks.Add(new Block(2, 440, 360, .9));
                pair.AddWire(0, Scheme.L(1));
                pair.AddWire(Scheme.R(1), 1);
                pair.AddWire(Scheme.L(1), Scheme.L(2));
                pair.AddWire(Scheme.R(1), Scheme.R(2));
                board.S = pair;
                Scheme before = pair.Copy();
                board.ConnectionLayout();
                SameConnectivity(before, pair);
                if (pair.Nodes.Count != 2 || pair.Nodes.Any(n => board.NodeDegree(n.Id) < 3)) throw new Exception("unnecessary junction in pair");
                string stable = Topology(pair);
                for (int i = 0; i < 20; i++)
                {
                    pair.Blocks[1].X = 440 + i;
                    pair.Blocks[1].Y = 360 - i;
                    board.SmartLayout();
                    if (stable != Topology(pair)) throw new Exception("move changed wires");
                    foreach (Wire w in pair.Wires) if (!OrthogonalPath(board.Route(w))) throw new Exception("ordinary diagonal");
                }
                SameConnectivity(before, pair);
                Console.WriteLine("OK: parallel pair, minimal junctions, stable wires after moving");
                Scheme bank = Scheme.Example(1, .9);
                board.S = bank;
                before = bank.Copy();
                board.ConnectionLayout();
                SameConnectivity(before, bank);
                if (bank.Nodes.Count != 2) throw new Exception("expected two real branch points");
                stable = Topology(bank);
                for (int i = 0; i < 20; i++)
                {
                    bank.Blocks[0].X = 440 + i;
                    bank.Blocks[1].X = 440 - i;
                    bank.Blocks[2].X = 440 + i * 2;
                    board.SmartLayout();
                    if (stable != Topology(bank)) throw new Exception("bank topology changed");
                    foreach (Wire w in bank.Wires) if (!OrthogonalPath(board.Route(w))) throw new Exception("bank diagonal");
                }
                SameConnectivity(before, bank);
                int input = bank.Wires.FindIndex(w => w.A == 0 || w.B == 0);
                bank.Wires.RemoveAt(input);
                board.CleanupAfterDelete();
                if (Engine.Calculate(bank).Path) throw new Exception("input magically reconnected");
                if (bank.Nodes.Any(n => board.NodeDegree(n.Id) < 3)) throw new Exception("orphan after delete");
                board.Connect(0, Scheme.L(2));
                if (Math.Abs(Engine.Calculate(bank).P - .999) > 1e-12) throw new Exception("reconnect bank");
                Console.WriteLine("OK: shifted bank, input delete and reconnect");
                Scheme mixed = new Scheme();
                mixed.Blocks.Add(new Block(1, 440, 240, .9));
                mixed.Blocks.Add(new Block(2, 440, 360, .9));
                mixed.Blocks.Add(new Block(3, 360, 100, .9));
                mixed.Blocks.Add(new Block(4, 620, 100, .9));
                mixed.AddWire(0, Scheme.L(1));
                mixed.AddWire(Scheme.R(1), 1);
                mixed.AddWire(0, Scheme.L(2));
                mixed.AddWire(Scheme.R(2), 1);
                mixed.AddWire(0, Scheme.L(3));
                mixed.AddWire(Scheme.R(3), Scheme.L(4));
                mixed.AddWire(Scheme.R(4), 1);
                board.S = mixed;
                before = mixed.Copy();
                board.ConnectionLayout();
                SameConnectivity(before, mixed);
                if (Math.Abs(Engine.Calculate(mixed).P - .9981) > 1e-12) throw new Exception("mixed reliability");
                stable = Topology(mixed);
                board.SmartLayout(true);
                if (stable != Topology(mixed)) throw new Exception("align changed wires");
                foreach (Wire w in mixed.Wires) if (!OrthogonalPath(board.Route(w))) throw new Exception("mixed diagonal");
                Console.WriteLine("OK: mixed branch, 99.81 percent, align preserves edges");
                Scheme bridge = Scheme.Example(3, .9);
                bridge.Blocks[4].Angle = 90;
                board.S = bridge;
                before = bridge.Copy();
                board.ConnectionLayout();
                SameConnectivity(before, bridge);
                stable = Topology(bridge);
                bridge.Blocks[0].Angle = 45;
                board.SmartLayout();
                if (stable != Topology(bridge)) throw new Exception("rotation changed wires");
                SameConnectivity(before, bridge);
                Console.WriteLine("OK: bridge and rotation preserve connectivity");
            }
        }
        Dictionary < Wire, PointF[] > routeCache = new Dictionary < Wire, PointF[] >();
        Scheme routeScheme;
        string routeStamp;
        string GeometryStamp()
        {
            return string.Join(";", S.Blocks.Select(b => b.Id + ":" + b.X + ":" + b.Y + ":" + b.Angle).Concat(S.Nodes.Select(n => n.Id + ":" + n.X.ToString("R", CultureInfo.InvariantCulture) + ":" + n.Y.ToString("R", CultureInfo.InvariantCulture))).Concat(S.Wires.Select(w => w.A + ":" + w.B + ":" + w.Straight + ":" + string.Join(",", w.Bends.Select(p => p.X.ToString("R", CultureInfo.InvariantCulture) + ":" + p.Y.ToString("R", CultureInfo.InvariantCulture)).ToArray()))).ToArray());
        }
        PointF[] Route(Wire w)
        {
            string stamp = GeometryStamp();
            if (routeScheme != S || routeStamp != stamp)
            {
                routeCache.Clear();
                routeScheme = S;
                routeStamp = stamp;
            }
            PointF[] cached;
            if (routeCache.TryGetValue(w, out cached)) return cached;
            PointF[] q = BaseRoute(w);
            if (!w.Straight && w.Bends.Count == 0 && moving < 0 && q.Zip(q.Skip(1), (a, b) => S.Blocks.Any(block => SegmentHits(block, a, b))).Any(hit => hit)) q = SmartRoute(w.A, w.B, AxisAligned(w.A) && AxisAligned(w.B));
            q = CleanPath(q);
            routeCache[w] = q;
            return q;
        }
        PointF[] BaseRoute(Wire w)
        {
            PointF x = Port(w.A), y = Port(w.B), a = Stub(w.A), b = Stub(w.B);
            if (w.Bends.Count > 0)
            {
                List < PointF > path = new List < PointF >
                {
                    x, a
                };
                path.AddRange(w.Bends);
                path.Add(b);
                path.Add(y);
                return path.ToArray();
            }
            if (w.Straight) return new []
            {
                x, y
            };
            if (w.A >= 16 || w.B >= 16)
            {
                if (w.A >= 16 && w.B >= 16 && Math.Abs(x.X - y.X) < .01f) return new []
                {
                    x, y
                };
                int terminal = w.A < 16 ? w.A : w.B < 16 ? w.B : - 1;
                if (terminal >= 0 && Math.Abs(Direction(terminal).X) > .999f)
                {
                    PointF t = Port(terminal), j = terminal == w.A ? y : x;
                    if ((j.X - t.X) * Direction(terminal).X >= 1)
                    {
                        PointF[] path = CleanPath(new []
                        {
                            t, new PointF(j.X, t.Y), j
                        });
                        if (terminal != w.A) Array.Reverse(path);
                        return path;
                    }
                }
                if ((Math.Abs(x.X - y.X) < .01f || Math.Abs(x.Y - y.Y) < .01f) && EndDirectionsOK(new []
                {
                    x, y
                }, Direction(w.A), Direction(w.B)) && !S.Blocks.Any(k => SegmentHits(k, x, y))) return new []
                {
                    x, y
                };
                if (moving >= 0 && AxisAligned(w.A) && AxisAligned(w.B)) return CleanPath(new []
                {
                    x, a, new PointF(b.X, a.Y), b, y
                });
                return SmartRoute(w.A, w.B, AxisAligned(w.A) && AxisAligned(w.B));
            }
            bool ah = Math.Abs(a.Y - x.Y) < .01f, bh = Math.Abs(b.Y - y.Y) < .01f, av = Math.Abs(a.X - x.X) < .01f, bv = Math.Abs(b.X - y.X) < .01f;
            if (ah && bh)
            {
                if (Math.Abs(x.Y - y.Y) < .01f && ((a.X > x.X && b.X < y.X && x.X < y.X) || (a.X < x.X && b.X > y.X && x.X > y.X))) return new []
                {
                    x, y
                };
                float mid = (a.X + b.X) / 2;
                bool facing = (a.X > x.X && b.X < y.X && a.X <= b.X) || (a.X < x.X && b.X > y.X && a.X >= b.X);
                if (facing) return new []
                {
                    x, new PointF(mid, x.Y), new PointF(mid, y.Y), y
                };
                float lane = Math.Min(466, Math.Max(14, (x.Y + y.Y) / 2 + (Math.Abs(x.Y - y.Y) < 1 ? 40 : 0)));
                return new []
                {
                    x, a, new PointF(a.X, lane), new PointF(b.X, lane), b, y
                };
            }
            if (av && bv)
            {
                float mid = (a.Y + b.Y) / 2;
                bool facing = (a.Y > x.Y && b.Y < y.Y && a.Y <= b.Y) || (a.Y < x.Y && b.Y > y.Y && a.Y >= b.Y);
                if (facing) return new []
                {
                    x, a, new PointF(a.X, mid), new PointF(b.X, mid), b, y
                };
                float lane = Math.Min(866, Math.Max(14, (x.X + y.X) / 2 + (Math.Abs(x.X - y.X) < 1 ? 40 : 0)));
                return new []
                {
                    x, a, new PointF(lane, a.Y), new PointF(lane, b.Y), b, y
                };
            }
            if (ah && bv) return new []
            {
                x, a, new PointF(b.X, a.Y), b, y
            };
            if (av && bh) return new []
            {
                x, a, new PointF(a.X, b.Y), b, y
            };
            return SmartRoute(w.A, w.B);
        }
        PointF ProjectOnSegment(PointF p, PointF a, PointF b)
        {
            float dx = b.X - a.X, dy = b.Y - a.Y, d = dx * dx + dy * dy;
            if (d < .0001f) return a;
            float t = Math.Max(0, Math.Min(1, ((p.X - a.X) * dx + (p.Y - a.Y) * dy) / d));
            return new PointF(a.X + t * dx, a.Y + t * dy);
        }
        bool FreeNodePosition(PointF p, int except)
        {
            return p.X >= 20 && p.X <= 860 && p.Y >= 20 && p.Y <= 460 && !S.Blocks.Any(b => HitBlock(b, p)) && !Ports().Any(n => n != except && Distance(Port(n), p) < 16);
        }
        PointF NodeSnap(PointF p)
        {
            return new PointF(Math.Max(20, Math.Min(860, (float) Math.Round(p.X / 10) * 10)), Math.Max(20, Math.Min(460, (float) Math.Round(p.Y / 10) * 10)));
        }
        public void AddFreeNode(Point pos)
        {
            CreateNode(Logical(pos), - 1);
        }
        void CreateNode(PointF pos, int from)
        {
            PointF p = NodeSnap(pos);
            if (!FreeNodePosition(p, - 1))
            {
                if (Hint != null) Hint("Выберите свободную точку на сетке.");
                return;
            }
            if (BeforeChange != null) BeforeChange();
            Junction j = S.AddNode(p.X, p.Y);
            if (from >= 0)
            {
                S.AddWire(from, j.Id);
                S.Wires[S.Wires.Count - 1].Straight = StraightNew;
            }
            Pending = - 1;
            Selected = - 1;
            SelectedWire = - 1;
            SelectedNode = j.Id;
            if (Changed != null) Changed();
            NotifySelection();
            if (Hint != null) Hint("Узел создан. Потяните его или соедините с другим контактом.");
        }
        public void BranchOnWire(int index, Point pos)
        {
            BranchAt(index, Logical(pos), - 1);
        }
        void BranchAt(int index, PointF pos, int from)
        {
            if (index < 0 || index >= S.Wires.Count) return;
            Wire old = S.Wires[index];
            PointF[] q = Route(old);
            PointF p = q[0];
            float best = float.MaxValue;
            int segment = 0;
            for (int i = 0; i < q.Length - 1; i++)
            {
                PointF z = ProjectOnSegment(pos, q[i], q[i + 1]);
                float d = Distance(pos, z);
                if (d < best)
                {
                    best = d;
                    p = z;
                    segment = i;
                }
            }
            if (from >= 0 && S.WiresJoin(from, old.A))
            {
                Pending = - 1;
                Invalidate();
                if (Hint != null) Hint("Эти точки уже соединены. Лишний провод не нужен.");
                return;
            }
            if (!FreeNodePosition(p, - 1))
            {
                if (from >= 0)
                {
                    int end = Distance(p, Port(old.A)) <= Distance(p, Port(old.B)) ? old.A : old.B;
                    Connect(from, end);
                    return;
                }
                if (Hint != null) Hint("Создайте узел чуть дальше от контакта или блока.");
                return;
            }
            if (BeforeChange != null) BeforeChange();
            Junction j = S.SplitWire(index, p.X, p.Y);
            j.Auto = from >= 0 && old.Bends.Count == 0 && !old.Straight && !StraightNew;
            if (old.Bends.Count > 0)
            {
                int cut = Math.Max(0, Math.Min(old.Bends.Count, segment - 1));
                S.Wires[index].Bends.AddRange(old.Bends.Take(cut));
                S.Wires[index + 1].Bends.AddRange(old.Bends.Skip(cut));
            }
            if (from >= 0 && !S.WiresJoin(from, j.Id))
            {
                S.AddWire(from, j.Id);
                S.Wires[S.Wires.Count - 1].Straight = StraightNew;
            }
            if (from >= 0) ConnectionLayout(from, old.A);
            else SmartLayout();
            Pending = - 1;
            Selected = - 1;
            SelectedWire = - 1;
            SelectedNode = - 1;
            if (Changed != null) Changed();
            NotifySelection();
            if (Hint != null) Hint("Узел ветвления создан. Можно передвинуть его вручную.");
        }
        public bool RotateBlock(int id, int delta)
        {
            Block b = S.Blocks.FirstOrDefault(q => q.Id == id);
            if (b == null) return false;
            int angle = (b.Angle + delta + 360) % 360;
            RectangleF r = BlockGeometryBounds(b.X, b.Y, angle);
            if (r.Left < 45 || r.Right > 835 || r.Top < 5 || r.Bottom > 475 || Overlaps(S, b.X, b.Y, id, angle))
            {
                if (Hint != null) Hint("Недостаточно места для поворота. Передвиньте блок.");
                return false;
            }
            if (BeforeChange != null) BeforeChange();
            b.Angle = angle;
            SmartLayout();
            Invalidate();
            if (Hint != null) Hint("Элемент E" + id + " повёрнут. Соединения сохранены.");
            return true;
        }
        public void SetWireStyle(int index, bool straight)
        {
            if (index < 0 || index >= S.Wires.Count) return;
            if (BeforeChange != null) BeforeChange();
            Wire w = S.Wires[index];
            w.Straight = straight;
            w.Bends.Clear();
            Invalidate();
            if (Hint != null) Hint(straight ? "Прямой провод (в том числе по диагонали)." : "Автоматическая форма провода.");
        }
        public void AddBend(int index, Point pos)
        {
            if (index < 0 || index >= S.Wires.Count) return;
            Wire w = S.Wires[index];
            PointF p = Logical(pos);
            PointF[] q = Route(w);
            int seg = 0;
            float best = float.MaxValue;
            for (int j = 0; j < q.Length - 1; j++)
            {
                float d = SegmentDistance(p, q[j], q[j + 1]);
                if (d < best)
                {
                    best = d;
                    seg = j;
                }
            }
            if (BeforeChange != null) BeforeChange();
            if (w.Bends.Count == 0)
            {
                w.Bends.Add(new PointF(Snap(p.X, 20, 860), Snap(p.Y, 20, 460)));
            } else
            {
                int at = Math.Max(0, Math.Min(w.Bends.Count, seg - 1));
                w.Bends.Insert(at, new PointF(Snap(p.X, 20, 860), Snap(p.Y, 20, 460)));
            }
            Selected = - 1;
            SelectedNode = - 1;
            SelectedWire = index;
            Invalidate();
            if (Hint != null) Hint("Тяните квадратную точку мышью, чтобы изменить форму провода.");
        }
        static float SegmentDistance(PointF p, PointF a, PointF b)
        {
            float dx = b.X - a.X, dy = b.Y - a.Y;
            float d = dx * dx + dy * dy;
            if (d == 0) return Distance(p, a);
            float t = Math.Max(0, Math.Min(1, ((p.X - a.X) * dx + (p.Y - a.Y) * dy) / d));
            return Distance(p, new PointF(a.X + t * dx, a.Y + t * dy));
        }
        int HitWire(PointF p)
        {
            int hit = - 1;
            float best = Pending >= 0 ? 12 : 7;
            for (int i = S.Wires.Count - 1; i >= 0; i--)
            {
                PointF[] q = Route(S.Wires[i]);
                for (int j = 1; j < q.Length; j++)
                {
                    float d = SegmentDistance(p, q[j - 1], q[j]);
                    if (d < best)
                    {
                        best = d;
                        hit = i;
                    }
                }
            }
            return hit;
        }
        PointF NearestOnWire(int index, PointF p)
        {
            PointF[] q = Route(S.Wires[index]);
            float best = float.MaxValue;
            PointF hit = q[0];
            for (int i = 1; i < q.Length; i++)
            {
                PointF z = ProjectOnSegment(p, q[i - 1], q[i]);
                float d = Distance(z, p);
                if (d < best)
                {
                    best = d;
                    hit = z;
                }
            }
            return hit;
        }
        void UpdateHover()
        {
            hoverPort = HitPort(mouse);
            hoverWire = - 1;
            hoverPoint = mouse;
            if (hoverPort >= 0) hoverPoint = Port(hoverPort);
            else if (Pending >= 0)
            {
                hoverWire = HitWire(mouse);
                if (hoverWire >= 0) hoverPoint = NearestOnWire(hoverWire, mouse);
            }
        }
        void TextAt(Graphics g, string t, float x, float y, float size, Color c, bool bold)
        {
            using (Font f = Style.Font(size, bold)) using (Brush b = new SolidBrush(c)) using (StringFormat sf = new StringFormat
            {
                Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center
            }) g.DrawString(t, f, b, new PointF(x, y), sf);
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
            PointF o = Offset;
            g.TranslateTransform(o.X, o.Y);
            g.ScaleTransform(ScaleFactor, ScaleFactor);
            using (Brush dot = new SolidBrush(Color.FromArgb(220, 230, 237))) for (int x = 20; x < 880; x += 20) for (int y = 20; y < 480; y += 20) g.FillEllipse(dot, x - 1, y - 1, 2, 2);
            for (int i = 0; i < S.Wires.Count; i++)
            {
                Wire w = S.Wires[i];
                using (Pen p = new Pen(Style.Teal, 2.5f))
                {
                    p.LineJoin = LineJoin.Round;
                    g.DrawLines(p, Route(w));
                }
            }
            if (SelectedWire >= 0 && SelectedWire < S.Wires.Count)
            {
                Wire w = S.Wires[SelectedWire];
                using (Pen p = new Pen(Style.Blue, 4))
                {
                    p.LineJoin = LineJoin.Round;
                    g.DrawLines(p, Route(w));
                }
            }
            if (guideX >= 0 || guideY >= 0)
            {
                using (Pen p = new Pen(Color.FromArgb(110, 120, 160, 185), 1))
                {
                    p.DashStyle = DashStyle.Dash;
                    if (guideX >= 0) g.DrawLine(p, guideX, 0, guideX, 480);
                    if (guideY >= 0) g.DrawLine(p, 0, guideY, 880, guideY);
                }
            }
            if (Pending >= 0)
            {
                using (Pen p = new Pen(Style.Blue, 2))
                {
                    p.DashStyle = DashStyle.Dash;
                    g.DrawLines(p, PreviewRoute(Pending, hoverPoint));
                }
                if (hoverPort >= 0 || hoverWire >= 0)
                {
                    using (Brush br = new SolidBrush(Color.FromArgb(65, 49, 164, 119))) g.FillEllipse(br, hoverPoint.X - 12, hoverPoint.Y - 12, 24, 24);
                    using (Pen pen = new Pen(Color.SeaGreen, 2)) g.DrawEllipse(pen, hoverPoint.X - 8, hoverPoint.Y - 8, 16, 16);
                }
            }
            foreach (Block b in S.Blocks)
            {
                GraphicsState state = g.Save();
                g.TranslateTransform(b.X, b.Y);
                g.RotateTransform(b.Angle);
                RectangleF r = new RectangleF( - 45, - 25, 90, 50);
                using (Brush sh = new SolidBrush(Color.FromArgb(22, 32, 47, 63))) g.FillRectangle(sh, r.X + 2, r.Y + 3, r.Width, r.Height);
                using (Brush bg = new SolidBrush(Demo && Failed.Contains(b.Id) ? Color.MistyRose : b.Id == Selected ? Style.Pale : Color.White)) g.FillRectangle(bg, r);
                using (Pen p = new Pen(b.Id == Selected ? Style.Blue : Style.Teal, b.Id == Selected ? 3 : 1.6f)) g.DrawRectangle(p, r.X, r.Y, r.Width, r.Height);
                using (Pen p = new Pen(Style.Teal, 2))
                {
                    g.DrawLine(p, - 55, 0, - 45, 0);
                    g.DrawLine(p, 45, 0, 55, 0);
                }
                g.RotateTransform( - b.Angle);
                TextAt(g, "E" + b.Id, 0, - 9, 11, Style.Ink, true);
                TextAt(g, Demo ? (Failed.Contains(b.Id) ? "Отказ" : "Работает") : "P = " + b.P.ToString("G6", CultureInfo.CurrentCulture), 0, 8, 7.5f, Demo && Failed.Contains(b.Id) ? Color.Firebrick : Style.Muted, false);
                g.Restore(state);
            }
            if (SelectedWire >= 0 && SelectedWire < S.Wires.Count)
            {
                foreach (PointF p in S.Wires[SelectedWire].Bends)
                {
                    using (Brush fill = new SolidBrush(Color.White)) g.FillRectangle(fill, p.X - 5, p.Y - 5, 10, 10);
                    using (Pen pen = new Pen(Style.Blue, 2)) g.DrawRectangle(pen, p.X - 5, p.Y - 5, 10, 10);
                }
            }
            foreach (int n in Ports())
            {
                PointF p = Port(n);
                bool active = n == Pending || n == SelectedNode || n == hoverPort;
                if (n >= 16)
                {
                    if (IsElbow(n) && !active) continue;
                    using (Brush b = new SolidBrush(active ? Style.Blue : Style.Teal)) g.FillEllipse(b, p.X - 4, p.Y - 4, 8, 8);
                    if (active) using (Pen pen = new Pen(Style.Blue, 1.4f)) g.DrawEllipse(pen, p.X - 8, p.Y - 8, 16, 16);
                    continue;
                }
                using (Brush b = new SolidBrush(active ? Style.Blue : Color.White)) g.FillEllipse(b, p.X - 5, p.Y - 5, 10, 10);
                using (Pen pen = new Pen(active ? Style.Blue : !Demo && n >= 2 && !PortHasWire(n) ? Color.FromArgb(188, 129, 54) : Style.Teal, 1.6f)) g.DrawEllipse(pen, p.X - 5, p.Y - 5, 10, 10);
            }
            TextAt(g, "ВХОД", 35, 265, 9, Style.Ink, true);
            TextAt(g, "ВЫХОД", 845, 265, 9, Style.Ink, true);
            if (S.Blocks.Count == 0 && !Demo)
            {
                TextAt(g, "Добавьте первый блок", 440, 175, 15, Style.Ink, true);
                TextAt(g, "Нажмите + Элемент или перетащите его сюда", 440, 200, 10, Style.Muted, false);
            }
        }
        void NotifySelection()
        {
            if (SelectionChanged != null) SelectionChanged();
            Invalidate();
        }
        public void Cancel()
        {
            guideX = guideY = - 1;
            hoverPort = hoverWire = - 1;
            Pending = - 1;
            portDown = false;
            moving = - 1;
            movingBend = - 1;
            movingNode = - 1;
            Capture = false;
            Invalidate();
            if (Hint != null) Hint("Перетащите блок или соедините два круглых контакта.");
        }
        void Connect(int a, int b)
        {
            Pending = - 1;
            if (a == b)
            {
                Invalidate();
                return;
            }
            if (S.WiresJoin(a, b))
            {
                if (Hint != null) Hint("Эти точки уже соединены проводами. Дополнительный провод не нужен.");
                Invalidate();
                return;
            }
            if (BeforeChange != null) BeforeChange();
            S.AddWire(a, b);
            S.Wires[S.Wires.Count - 1].Straight = StraightNew;
            ConnectionLayout(a, b);
            Selected = - 1;
            SelectedWire = - 1;
            SelectedNode = - 1;
            if (Changed != null) Changed();
            NotifySelection();
            if (Hint != null) Hint("Провод добавлен. Узлы выровнены автоматически.");
        }
        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            Focus();
            mouse = Logical(e.Location);
            UpdateHover();
            if (Demo)
            {
                if (e.Button == MouseButtons.Left)
                {
                    Block item = S.Blocks.LastOrDefault(x => HitBlock(x, mouse));
                    if (item != null)
                    {
                        if (!Failed.Add(item.Id)) Failed.Remove(item.Id);
                        if (DemoChanged != null) DemoChanged();
                        Invalidate();
                    }
                }
                return;
            }
            if (e.Button == MouseButtons.Right)
            {
                Cancel();
                Block target = S.Blocks.LastOrDefault(x => HitBlock(x, mouse));
                Selected = target == null ? - 1 : target.Id;
                int port = HitPort(mouse);
                SelectedNode = port >= 16 ? port : - 1;
                SelectedWire = target == null && SelectedNode < 0 ? HitWire(mouse) : - 1;
                NotifySelection();
                return;
            }
            if (e.Button != MouseButtons.Left) return;
            if (SelectedWire >= 0 && SelectedWire < S.Wires.Count)
            {
                List < PointF > bends = S.Wires[SelectedWire].Bends;
                for (int i = 0; i < bends.Count; i++) if (Distance(bends[i], mouse) < 10)
                {
                    movingBend = i;
                    bendMoved = false;
                    Capture = true;
                    return;
                }
            }
            int n = HitPort(mouse);
            if (n >= 16 && Pending < 0)
            {
                SelectedNode = n;
                Selected = - 1;
                SelectedWire = - 1;
                movingNode = n;
                nodeMoved = false;
                nodeStart = mouse;
                nodeOrigin = Port(n);
                movingRail = RailFor(n);
                Capture = true;
                NotifySelection();
                if (Hint != null) Hint(movingRail.Count >= 1 ? "Тяните влево или вправо: вся шина перемещается целиком." : "Перетащите узел или нажмите на него для соединения.");
                return;
            }
            if (n >= 0)
            {
                SelectedNode = - 1;
                portDown = true;
                downPort = n;
                if (Pending >= 0 && Pending != n)
                {
                    Connect(Pending, n);
                    portDown = false;
                    return;
                }
                if (Pending == n)
                {
                    Pending = - 1;
                    portDown = false;
                    Invalidate();
                    return;
                }
                Pending = n;
                Selected = - 1;
                SelectedWire = - 1;
                NotifySelection();
                Capture = true;
                if (Hint != null) Hint("Нажмите на контакт или провод. Esc — отмена.");
                return;
            }
            if (Pending >= 0)
            {
                int from = Pending;
                int hit = HitWire(mouse);
                if (hit >= 0)
                {
                    BranchAt(hit, mouse, from);
                    return;
                }
                if (!S.Blocks.Any(z => HitBlock(z, mouse)))
                {
                    Cancel();
                    return;
                }
                Cancel();
            }
            SelectedNode = - 1;
            Block b = S.Blocks.LastOrDefault(x => HitBlock(x, mouse));
            if (b != null)
            {
                Selected = b.Id;
                SelectedWire = - 1;
                moving = b.Id;
                moved = false;
                startMouse = mouse;
                startX = b.X;
                startY = b.Y;
                Capture = true;
                NotifySelection();
                return;
            }
            Selected = - 1;
            SelectedWire = HitWire(mouse);
            NotifySelection();
            if (SelectedWire >= 0 && Hint != null) Hint("Провод выбран. Delete — удалить.");
        }
        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            mouse = Logical(e.Location);
            if (moving < 0) UpdateHover();
            else
            {
                hoverPort = hoverWire = - 1;
            }
            if (Demo)
            {
                Cursor = S.Blocks.Any(b => HitBlock(b, mouse)) ? Cursors.Hand : Cursors.Default;
                return;
            }
            if (movingNode >= 16 && e.Button == MouseButtons.Left)
            {
                if (Distance(mouse, nodeStart) > 4 || nodeMoved)
                {
                    PointF delta = Minus(mouse, nodeStart);
                    if (movingRail.Count >= 1)
                    {
                        if (MoveRail(nodeOrigin.X + (float) Math.Round(delta.X / 10) * 10)) Invalidate();
                    } else
                    {
                        Junction j = S.Nodes.FirstOrDefault(k => k.Id == movingNode);
                        PointF p = new PointF(Math.Max(20, Math.Min(860, nodeOrigin.X + (float) Math.Round(delta.X / 10) * 10)), Math.Max(20, Math.Min(460, nodeOrigin.Y + (float) Math.Round(delta.Y / 10) * 10)));
                        if (j != null && Distance(new PointF(j.X, j.Y), p) > .01f && FreeNodePosition(p, j.Id))
                        {
                            if (!nodeMoved)
                            {
                                if (BeforeChange != null) BeforeChange();
                                nodeMoved = true;
                            }
                            j.X = p.X;
                            j.Y = p.Y;
                            j.Auto = false;
                            Invalidate();
                        }
                    }
                }
                return;
            }
            if (movingBend >= 0 && SelectedWire >= 0 && SelectedWire < S.Wires.Count && e.Button == MouseButtons.Left)
            {
                if (!bendMoved)
                {
                    if (BeforeChange != null) BeforeChange();
                    bendMoved = true;
                }
                S.Wires[SelectedWire].Bends[movingBend] = new PointF(Snap(mouse.X, 20, 860), Snap(mouse.Y, 20, 460));
                Invalidate();
                return;
            }
            if (moving >= 0 && e.Button == MouseButtons.Left)
            {
                Block b = S.Blocks.FirstOrDefault(x => x.Id == moving);
                if (b != null && (moved || Distance(mouse, startMouse) > 2))
                {
                    Point p = DragPosition(b, startX + mouse.X - startMouse.X, startY + mouse.Y - startMouse.Y, (ModifierKeys & Keys.Alt) == Keys.Alt);
                    if (!BodiesOverlap(S, p.X, p.Y, b.Id, b.Angle))
                    {
                        if (p.X != b.X || p.Y != b.Y)
                        {
                            if (!moved)
                            {
                                if (BeforeChange != null) BeforeChange();
                                moved = true;
                            }
                            b.X = p.X;
                            b.Y = p.Y;
                        }
                        if (Hint != null) Hint("Свободное перемещение. Alt — без направляющих. Провода подстроятся.");
                    } else
                    {
                        guideX = guideY = - 1;
                        if (Hint != null) Hint("Здесь находится другой блок. Потяните дальше в свободное место.");
                    }
                }
                Cursor = Cursors.SizeAll;
                Invalidate();
                return;
            }
            Cursor = HitPort(mouse) >= 0 ? Cursors.Cross : S.Blocks.Any(b => HitBlock(b, mouse)) ? Cursors.SizeAll : Cursors.Default;
            Invalidate();
        }
        protected override void OnMouseUp(MouseEventArgs e)
        {
            base.OnMouseUp(e);
            mouse = Logical(e.Location);
            UpdateHover();
            guideX = guideY = - 1;
            if (Demo) return;
            if (e.Button == MouseButtons.Right)
            {
                if (ContextRequested != null) ContextRequested(Selected, SelectedWire, e.Location);
                return;
            }
            if (e.Button != MouseButtons.Left) return;
            if (movingNode >= 16)
            {
                int id = movingNode;
                movingNode = - 1;
                Capture = false;
                if (!nodeMoved)
                {
                    Pending = id;
                    if (Hint != null) Hint("Нажмите на другой контакт или на провод.");
                } else if (Hint != null) Hint(movingRail.Count >= 1 ? "Шина перемещена целиком. Её положение зафиксировано." : "Узел перемещён. Соединения сохранены.");
                movingRail.Clear();
                Invalidate();
                return;
            }
            if (movingBend >= 0)
            {
                movingBend = - 1;
                Capture = false;
                Invalidate();
                return;
            }
            if (portDown)
            {
                int n = HitPort(mouse);
                if (n >= 0 && n != downPort && Pending >= 0) Connect(Pending, n);
                else if (n < 0 && Pending >= 0 && Distance(mouse, Port(downPort)) > 18)
                {
                    int hit = HitWire(mouse);
                    if (hit >= 0) BranchAt(hit, mouse, Pending);
                    else if (!S.Blocks.Any(z => HitBlock(z, mouse)))
                    {
                        Pending = - 1;
                        if (Hint != null) Hint("Провод не подключён. Выберите контакт или существующий провод.");
                    }
                }
                portDown = false;
            }
            if (moving >= 0)
            {
                moving = - 1;
                routeCache.Clear();
                if (moved)
                {
                    SmartLayout();
                    hoverPort = hoverWire = - 1;
                    if (Changed != null) Changed();
                    if (Hint != null) Hint("Блок перемещён. Все соединения и значения P сохранены.");
                }
                moved = false;
            }
            Capture = false;
            Invalidate();
        }
        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e);
            hoverPort = hoverWire = - 1;
            Invalidate();
        }
        protected override void OnMouseDoubleClick(MouseEventArgs e)
        {
            base.OnMouseDoubleClick(e);
            if (Demo || e.Button != MouseButtons.Left) return;
            Block b = S.Blocks.LastOrDefault(x => HitBlock(x, Logical(e.Location)));
            if (b != null && EditRequested != null)
            {
                Cancel();
                EditRequested(b.Id);
            }
        }
        public static int Snap(float n, int min, int max)
        {
            return Math.Max(min, Math.Min(max, (int) Math.Round(n / 20f) * 20));
        }
        public static bool Inside(int x, int y, int angle)
        {
            RectangleF r = BlockGeometryBounds(x, y, angle);
            return r.Left >= 45 && r.Right <= 835 && r.Top >= 5 && r.Bottom <= 475;
        }
        public static bool Overlaps(Scheme s, int x, int y, int except, int angle = 0)
        {
            Block candidate = new Block(except, x, y, 0)
            {
                Angle = angle
            };
            return BodiesOverlap(s, x, y, except, angle) || s.Nodes.Any(n => NodeInBlock(candidate, new PointF(n.X, n.Y)));
        }
        protected override void OnDragEnter(DragEventArgs e)
        {
            e.Effect = e.Data.GetDataPresent(DataFormats.StringFormat) ? DragDropEffects.Copy : DragDropEffects.None;
        }
        protected override void OnDragOver(DragEventArgs e)
        {
            e.Effect = e.Data.GetDataPresent(DataFormats.StringFormat) ? DragDropEffects.Copy : DragDropEffects.None;
        }
        protected override void OnDragDrop(DragEventArgs e)
        {
            if (!Demo && e.Data.GetDataPresent(DataFormats.StringFormat) && Convert.ToString(e.Data.GetData(DataFormats.StringFormat)) == "reliability-block" && DropBlock != null) DropBlock(Logical(PointToClient(new Point(e.X, e.Y))));
        }
    }
    public class ParameterForm : Form
    {
        TextBox value;
        Label preview;
        Button save;
        public double P;
        public static string Num(double v)
        {
            return v.ToString("G15", CultureInfo.CurrentCulture);
        }
        public static bool Parse(string t, out double x)
        {
            return double.TryParse((t ?? "").Trim().Replace(',', '.'), NumberStyles.Float, CultureInfo.InvariantCulture, out x) && !double.IsNaN(x) && !double.IsInfinity(x);
        }
        public ParameterForm(Block b)
        {
            Text = b.Id == 0 ? "Надёжность всех элементов" : "Надёжность E" + b.Id;
            StartPosition = FormStartPosition.CenterParent;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            ClientSize = new Size(420, 265);
            BackColor = Color.White;
            Font = Style.Font(10);
            AutoScaleMode = AutoScaleMode.Dpi;
            TableLayoutPanel t = new TableLayoutPanel
            {
                Dock = DockStyle.Fill, Padding = new Padding(20), ColumnCount = 1, RowCount = 5
            };
            Controls.Add(t);
            foreach (int h in new []
            {
                38, 28, 34, 40, 44
            }) t.RowStyles.Add(new RowStyle(SizeType.Absolute, h));
            Label head = Style.Label(b.Id == 0 ? "Все элементы" : "Элемент E" + b.Id, 18, true);
            head.Dock = DockStyle.Fill;
            t.Controls.Add(head, 0, 0);
            Label label = Style.Label("P — вероятность от 0 до 1", 10, true);
            label.Dock = DockStyle.Fill;
            t.Controls.Add(label, 0, 1);
            value = new TextBox
            {
                Dock = DockStyle.Fill, Font = Style.Font(13), Text = Num(b.P)
            };
            t.Controls.Add(value, 0, 2);
            preview = Style.Label("", 11, true);
            preview.Dock = DockStyle.Fill;
            t.Controls.Add(preview, 0, 3);
            TableLayoutPanel buttons = new TableLayoutPanel
            {
                Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1, Margin = new Padding(0)
            };
            buttons.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            buttons.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            t.Controls.Add(buttons, 0, 4);
            save = Style.Button("Сохранить", true);
            save.Dock = DockStyle.Fill;
            buttons.Controls.Add(save, 0, 0);
            Button cancel = Style.Button("Отмена");
            cancel.Dock = DockStyle.Fill;
            cancel.DialogResult = DialogResult.Cancel;
            buttons.Controls.Add(cancel, 1, 0);
            CancelButton = cancel;
            AcceptButton = save;
            value.TextChanged += (x, e) => ValidateInput();
            save.Click += (x, e) =>
            {
                if (ValidateInput())
                {
                    DialogResult = DialogResult.OK;
                    Close();
                }
            };
            Shown += (x, e) =>
            {
                value.Focus();
                value.SelectAll();
            };
            ValidateInput();
        }
        bool ValidateInput()
        {
            double v;
            bool valid = Parse(value.Text, out v) && v >= 0 && v <= 1;
            if (valid) P = v;
            save.Enabled = valid;
            preview.ForeColor = valid ? Style.Teal : Color.Firebrick;
            preview.Text = valid ? "Надёжность: " + Num(P * 100) + " %" : "Введите число от 0 до 1.";
            return valid;
        }
    }
    // Главное окно: кнопки, таблица и результат.
    public class MainForm : Form
    {
        Board board = new Board();
        Stack < Scheme > history = new Stack < Scheme >(), future = new Stack < Scheme >();
        Label count, status, result, details, prob;
        Button add, undo, calc, redo, editSelected, rotateSelected, copySelected, parallelSelected, insertSelected, demoButton, arrangeButton;
        Label selectionLabel;
        FlowLayoutPanel toolbar, contextToolbar;
        DataGridView elements;
        Label liveLabel;
        Button remove;
        bool live = true, refreshing = false;
        double ? previousP;
        Point dragStart;
        bool dragging, dragged;
        SplitContainer split;
        FlowLayoutPanel Column()
        {
            return new FlowLayoutPanel
            {
                Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown, WrapContents = false, AutoScroll = true, Padding = new Padding(12), BackColor = Color.White
            };
        }
        void Put(FlowLayoutPanel p, Control c, int height)
        {
            c.Width = Math.Max(130, p.ClientSize.Width - p.Padding.Horizontal - 4);
            c.Height = height;
            c.Margin = new Padding(0, 3, 0, 3);
            p.Controls.Add(c);
        }
        void Fit(FlowLayoutPanel p)
        {
            Action fit = () =>
            {
                foreach (Control c in p.Controls) c.Width = Math.Max(100, p.ClientSize.Width - p.Padding.Horizontal - 4);
            };
            p.ClientSizeChanged += (s, e) => fit();
            p.Layout += (s, e) =>
            {
                int width = Math.Max(100, p.ClientSize.Width - p.Padding.Horizontal - 4);
                foreach (Control c in p.Controls) if (c.Width != width) c.Width = width;
            };
            fit();
        }
        public MainForm()
        {
            Text = "Счётчик резервирующей надёжности";
            StartPosition = FormStartPosition.CenterScreen;
            Size = new Size(1450, 820);
            MinimumSize = new Size(1050, 680);
            BackColor = Style.Back;
            Font = Style.Font(10);
            KeyPreview = true;
            AutoScaleMode = AutoScaleMode.Dpi;
            TableLayoutPanel root = new TableLayoutPanel
            {
                Dock = DockStyle.Fill, RowCount = 3, ColumnCount = 1, Padding = new Padding(12), BackColor = Style.Back
            };
            root.RowStyles.Add(new RowStyle(SizeType.Absolute, 158));
            root.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            root.RowStyles.Add(new RowStyle(SizeType.Absolute, 40));
            Controls.Add(root);
            TableLayoutPanel head = new TableLayoutPanel
            {
                Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 2, BackColor = Style.Back
            };
            head.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            head.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 180));
            head.RowStyles.Add(new RowStyle(SizeType.Absolute, 42));
            head.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            Label title = Style.Label("Счётчик резервирующей надёжности", 20, true);
            title.Dock = DockStyle.Fill;
            head.Controls.Add(title, 0, 0);
            Label sub = Style.Label("Конструктор схем из 1–7 элементов", 10);
            sub.Dock = DockStyle.Fill;
            sub.ForeColor = Style.Muted;
            head.Controls.Add(sub, 0, 1);
            Button help = Style.Button("?  Как пользоваться");
            help.Dock = DockStyle.Fill;
            head.Controls.Add(help, 1, 0);
            help.Click += (s, e) => Welcome();
            root.Controls.Add(head, 0, 0);
            head.RowCount = 4;
            head.RowStyles[1].SizeType = SizeType.Absolute;
            head.RowStyles[1].Height = 26;
            head.RowStyles.Add(new RowStyle(SizeType.Absolute, 41));
            head.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            toolbar = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill, WrapContents = false, AutoScroll = true, Margin = new Padding(0), Padding = new Padding(0, 2, 0, 0)
            };
            head.Controls.Add(toolbar, 0, 2);
            head.SetColumnSpan(toolbar, 2);
            contextToolbar = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill, WrapContents = false, AutoScroll = true, Margin = new Padding(0), Padding = new Padding(0, 2, 0, 0)
            };
            head.Controls.Add(contextToolbar, 0, 3);
            head.SetColumnSpan(contextToolbar, 2);
            FlowLayoutPanel right = Column();
            split = new SplitContainer
            {
                Dock = DockStyle.Fill, Margin = new Padding(0), Orientation = Orientation.Vertical, BackColor = Style.Back, Size = new Size(1000, 550), SplitterWidth = 8, FixedPanel = FixedPanel.Panel2
            };
            split.SplitterDistance = 665;
            split.Panel1MinSize = 330;
            split.Panel2MinSize = 285;
            root.Controls.Add(split, 0, 1);
            split.Panel2.Controls.Add(right);
            add = Tool("+ Элемент", 118, true);
            count = Style.Label("0 / 7", 10);
            count.Width = 58;
            count.Height = 36;
            toolbar.Controls.Add(count);
            add.MouseDown += (s, e) =>
            {
                dragStart = e.Location;
                dragging = e.Button == MouseButtons.Left;
                dragged = false;
            };
            add.MouseMove += (s, e) =>
            {
                if (dragging && e.Button == MouseButtons.Left && (Math.Abs(e.X - dragStart.X) > 6 || Math.Abs(e.Y - dragStart.Y) > 6))
                {
                    dragging = false;
                    dragged = true;
                    add.DoDragDrop("reliability-block", DragDropEffects.Copy);
                }
            };
            add.MouseUp += (s, e) => dragging = false;
            add.Click += (s, e) =>
            {
                if (!dragged) AddBlock(new PointF(440, 240));
                dragged = false;
            };
            editSelected = Tool("Изменить P", 115);
            editSelected.Click += (s, e) => Edit(board.Selected);
            rotateSelected = Tool("Повернуть", 105);
            rotateSelected.Click += (s, e) => board.RotateBlock(board.Selected, 45);
            copySelected = Tool("Копировать", 108);
            copySelected.Click += (s, e) => CopyBlock();
            parallelSelected = Tool("+ Параллельно", 145);
            parallelSelected.Click += (s, e) => AddParallel();
            insertSelected = Tool("Вставить блок", 145);
            insertSelected.Click += (s, e) => InsertBlock();
            remove = Tool("Удалить", 85);
            remove.Click += (s, e) => Delete();
            undo = Tool("↶", 45);
            undo.Click += (s, e) => Undo();
            redo = Tool("↷", 45);
            redo.Click += (s, e) => Redo();
            arrangeButton = Tool("Выровнять узлы", 160);
            arrangeButton.Click += (s, e) => Arrange();
            Button clear = Tool("Очистить", 92);
            clear.Click += (s, e) =>
            {
                if (board.Demo) return;
                if (board.S.Blocks.Count == 0 && board.S.Wires.Count == 0 && board.S.Nodes.Count == 0) return;
                if (MessageBox.Show(this, "Удалить все блоки и провода?", "Очистить схему", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
                Remember();
                board.S = new Scheme();
                ResetSelection();
                RefreshState();
            };
            demoButton = Tool("Проверить отказ", 165);
            demoButton.Click += (s, e) => ToggleDemo();
            Label actions = Style.Label("Объект:", 10);
            actions.Width = 90;
            actions.Height = 36;
            contextToolbar.Controls.Add(actions);
            foreach (Button action in new []
            {
                editSelected, rotateSelected, copySelected, parallelSelected, insertSelected, remove
            }) contextToolbar.Controls.Add(action);
            Button file = Tool("Файл ▾", 90);
            file.Click += (s, e) =>
            {
                ContextMenuStrip menu = new ContextMenuStrip();
                menu.Items.Add("Сохранить схему…", null, (a1, a2) => SaveScheme());
                menu.Items.Add("Открыть схему…", null, (a1, a2) => OpenScheme());
                menu.Items.Add("Сохранить картинку PNG…", null, (a1, a2) => ExportImage());
                menu.Closed += (a1, a2) => BeginInvoke(new Action(() => menu.Dispose()));
                menu.Show(file, new Point(0, file.Height));
            };
            ToolTip tip = new ToolTip();
            tip.SetToolTip(add, "Нажмите или перетащите на сетку");
            tip.SetToolTip(undo, "Отменить последнее действие (Ctrl+Z)");
            tip.SetToolTip(redo, "Вернуть действие (Ctrl+Y)");
            tip.SetToolTip(arrangeButton, "Автоматически выровнять точки ветвления, не меняя схему");
            tip.SetToolTip(insertSelected, "Выберите провод и вставьте в него новый элемент");
            TableLayoutPanel center = new TableLayoutPanel
            {
                Dock = DockStyle.Fill, RowCount = 3, ColumnCount = 1, Margin = new Padding(0), BackColor = Color.White, Padding = new Padding(8)
            };
            center.RowStyles.Add(new RowStyle(SizeType.Absolute, 40));
            center.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            center.RowStyles.Add(new RowStyle(SizeType.Absolute, 52));
            split.Panel1.Controls.Add(center);
            TableLayoutPanel tools = new TableLayoutPanel
            {
                Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1, Margin = new Padding(0)
            };
            tools.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            tools.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 190));
            selectionLabel = Style.Label("Соберите схему", 11, true);
            selectionLabel.Dock = DockStyle.Fill;
            tools.Controls.Add(selectionLabel, 0, 0);
            ComboBox wireMode = new ComboBox
            {
                Dock = DockStyle.Fill, DropDownStyle = ComboBoxStyle.DropDownList, Font = Style.Font(10), Margin = new Padding(0, 6, 0, 0)
            };
            wireMode.Items.AddRange(new object[]
            {
                "Провод: авто (углы)", "Провод: прямой / диагональ"
            });
            wireMode.SelectedIndex = 0;
            wireMode.SelectedIndexChanged += (s, e) =>
            {
                board.StraightNew = wireMode.SelectedIndex == 1;
                board.Invalidate();
            };
            tools.Controls.Add(wireMode, 1, 0);
            center.Controls.Add(tools, 0, 0);
            board.Dock = DockStyle.Fill;
            board.Margin = new Padding(0);
            center.Controls.Add(board, 0, 1);
            Label guide = Style.Label("Тяните провод от кружка к кружку или к линии. Двойной щелчок по блоку — изменить P.\r\nУзлы выравниваются сами. Можно перетащить узел или нажать «Выровнять узлы».", 9);
            guide.ForeColor = Style.Muted;
            guide.Dock = DockStyle.Fill;
            center.Controls.Add(guide, 0, 2);
            Put(right, Style.Label("Надёжность системы", 12, true), 32);
            calc = Style.Button("Обновить расчёт (F5)");
            calc.Click += (x, e) => Calculate();
            liveLabel = Style.Label("Автоматический расчёт", 10, true);
            liveLabel.ForeColor = Style.Muted;
            Put(right, liveLabel, 38);
            result = Style.Label("—", 26, true);
            result.ForeColor = Style.Teal;
            Put(right, result, 49);
            prob = Style.Label("P = —", 13, true);
            Put(right, prob, 30);
            details = Style.Label("Соберите схему от входа к выходу.", 10);
            Put(right, details, 55);
            Put(right, Style.Label("Надёжность элементов", 11, true), 30);
            Put(right, Style.Label("Дважды нажмите на P или % в таблице.", 9), 29);
            elements = new DataGridView
            {
                AllowUserToAddRows = false, AllowUserToDeleteRows = false, AllowUserToResizeRows = false, AutoGenerateColumns = false, AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill, RowHeadersVisible = false, MultiSelect = false, SelectionMode = DataGridViewSelectionMode.CellSelect, EditMode = DataGridViewEditMode.EditOnKeystrokeOrF2, Font = Style.Font(10), BackgroundColor = Color.White, BorderStyle = BorderStyle.None, GridColor = Style.Line, EnableHeadersVisualStyles = false, ColumnHeadersHeight = 30, ColumnHeadersHeightSizeMode = DataGridViewColumnHeadersHeightSizeMode.DisableResizing
            };
            elements.ColumnHeadersDefaultCellStyle.BackColor = Style.Pale;
            elements.ColumnHeadersDefaultCellStyle.ForeColor = Style.Ink;
            elements.ColumnHeadersDefaultCellStyle.Font = Style.Font(10, true);
            elements.DefaultCellStyle.ForeColor = Style.Ink;
            elements.DefaultCellStyle.SelectionBackColor = Style.Pale;
            elements.DefaultCellStyle.SelectionForeColor = Style.Ink;
            elements.AlternatingRowsDefaultCellStyle.BackColor = Color.FromArgb(248, 251, 252);
            elements.RowTemplate.Height = 26;
            elements.Columns.Add(new DataGridViewTextBoxColumn
            {
                Name = "Block", HeaderText = "Блок", ReadOnly = true, FillWeight = 50, SortMode = DataGridViewColumnSortMode.NotSortable
            });
            elements.Columns.Add(new DataGridViewTextBoxColumn
            {
                Name = "P", HeaderText = "P", FillWeight = 100, SortMode = DataGridViewColumnSortMode.NotSortable
            });
            elements.Columns.Add(new DataGridViewTextBoxColumn
            {
                Name = "Percent", HeaderText = "%", FillWeight = 85, SortMode = DataGridViewColumnSortMode.NotSortable
            });
            Put(right, elements, 220);
            elements.CellClick += (x, e) =>
            {
                if (e.RowIndex < 0 || refreshing) return;
                board.Selected = (int) elements.Rows[e.RowIndex].Tag;
                board.SelectedWire = - 1;
                board.SelectedNode = - 1;
                board.Invalidate();
                UpdateSelection();
            };
            elements.CellDoubleClick += (x, e) =>
            {
                if (e.RowIndex >= 0 && e.ColumnIndex > 0) elements.BeginEdit(true);
                else if (e.RowIndex >= 0) Edit((int) elements.Rows[e.RowIndex].Tag);
            };
            elements.CellValidating += (x, e) =>
            {
                if (refreshing || e.RowIndex < 0 || e.ColumnIndex < 1 || !elements.IsCurrentCellInEditMode) return;
                double v;
                string raw = Convert.ToString(e.FormattedValue);
                if (e.ColumnIndex == 2) raw = raw.Trim().TrimEnd('%');
                if (!ParameterForm.Parse(raw, out v) || v < 0 || v >(e.ColumnIndex == 1 ? 1 : 100))
                {
                    e.Cancel = true;
                    elements.Rows[e.RowIndex].ErrorText = "Введите число от 0 до " + (e.ColumnIndex == 1 ? "1" : "100");
                    status.Text = elements.Rows[e.RowIndex].ErrorText + ". Esc — отмена.";
                } else elements.Rows[e.RowIndex].ErrorText = "";
            };
            elements.CellEndEdit += (x, e) =>
            {
                if (refreshing || e.RowIndex < 0 || e.ColumnIndex < 1) return;
                DataGridViewRow row = elements.Rows[e.RowIndex];
                row.ErrorText = "";
                Block block = board.S.Blocks.FirstOrDefault(b => b.Id == (int) row.Tag);
                if (block == null) return;
                double v;
                string raw = Convert.ToString(row.Cells[e.ColumnIndex].Value).Trim().TrimEnd('%');
                if (!ParameterForm.Parse(raw, out v)) return;
                if (e.ColumnIndex == 2) v /= 100;
                if (v < 0 || v > 1) return;
                if (v == block.P) return;
                Remember();
                block.P = v;
                row.Cells[1].Value = F(v);
                row.Cells[2].Value = F(v * 100);
                board.Invalidate();
                if (live) UpdateResult();
                status.Text = "Надёжность E" + block.Id + " изменена.";
            };
            elements.CellMouseDown += (x, e) =>
            {
                if (e.RowIndex < 0 || e.Button != MouseButtons.Right || elements.IsCurrentCellInEditMode) return;
                board.Selected = (int) elements.Rows[e.RowIndex].Tag;
                board.SelectedWire = - 1;
                board.SelectedNode = - 1;
                board.Invalidate();
                UpdateSelection();
                MenuFor(board.Selected, - 1, elements, elements.PointToClient(Cursor.Position));
            };
            Button theory = Style.Button("Как это рассчитано?");
            Put(right, theory, 35);
            theory.Click += (x, e) => Explain();
            status = Style.Label("Добавьте первый элемент и соедините его контакты.", 10);
            status.Dock = DockStyle.Fill;
            status.Padding = new Padding(8, 0, 8, 0);
            status.BackColor = Color.White;
            root.Controls.Add(status, 0, 2);
            Fit(right);
            result.SizeChanged += (s, e) => FitResult();
            prob.SizeChanged += (s, e) => FitResult();
            board.BeforeChange = Remember;
            board.Changed = RefreshState;
            board.SelectionChanged = () =>
            {
                board.Invalidate();
                UpdateSelection();
            };
            board.Hint = t => status.Text = t;
            board.DropBlock = AddBlock;
            board.ContextRequested = (id, w, p) => MenuFor(id, w, board, p);
            board.EditRequested = Edit;
            board.DemoChanged = UpdateDemo;
            KeyDown += (s, e) =>
            {
                if (elements.IsCurrentCellInEditMode) return;
                if (board.Demo)
                {
                    if (e.KeyCode == Keys.Escape) ToggleDemo();
                    return;
                }
                if (e.Control && e.KeyCode == Keys.Y)
                {
                    Redo();
                    e.Handled = true;
                    e.SuppressKeyPress = true;
                } else if (e.KeyCode == Keys.F5)
                {
                    Calculate();
                    e.Handled = true;
                    e.SuppressKeyPress = true;
                } else if (e.Control && e.KeyCode == Keys.Z)
                {
                    Undo();
                    e.Handled = true;
                    e.SuppressKeyPress = true;
                } else if (e.KeyCode == Keys.Escape)
                {
                    board.Cancel();
                    e.Handled = true;
                } else if (e.KeyCode == Keys.R && board.Selected >= 0)
                {
                    board.RotateBlock(board.Selected, e.Shift ? - 45 : 45);
                    e.Handled = true;
                    e.SuppressKeyPress = true;
                } else if (e.KeyCode == Keys.Delete)
                {
                    Delete();
                    e.Handled = true;
                    e.SuppressKeyPress = true;
                }
            };
            RefreshState();
            Shown += (s, e) => Welcome();
        }
        Button Tool(string text, int width, bool primary = false)
        {
            Button b = Style.Button(text, primary);
            b.Width = width;
            b.Height = 36;
            b.Margin = new Padding(0, 0, 5, 0);
            toolbar.Controls.Add(b);
            return b;
        }
        void UpdateSelection()
        {
            bool block = board.Selected >= 0, wire = board.SelectedWire >= 0, active = !board.Demo;
            remove.Enabled = active && (block || wire || board.SelectedNode >= 16);
            editSelected.Enabled = rotateSelected.Enabled = active && block;
            copySelected.Enabled = parallelSelected.Enabled = active && block && board.S.Blocks.Count < 7;
            insertSelected.Enabled = active && wire && board.S.Blocks.Count < 7;
            selectionLabel.Text = block ? "Выбран E" + board.Selected + " — действия сверху" : wire ? "Выбран провод — можно вставить блок" : board.SelectedNode >= 16 ? "Узел — перетащите его мышью" : "Соберите схему";
        }
        void SaveScheme()
        {
            using (SaveFileDialog d = new SaveFileDialog
            {
                Filter = "Схема надёжности (*.rel)|*.rel", DefaultExt = "rel", AddExtension = true, FileName = "Схема.rel"
            })
            {
                if (d.ShowDialog(this) != DialogResult.OK) return;
                try
                {
                    File.WriteAllLines(d.FileName, SchemeFile.Encode(board.S));
                    status.Text = "Схема сохранена.";
                } catch (Exception ex)
                {
                    MessageBox.Show(this, ex.Message, "Не удалось сохранить");
                }
            }
        }
        void OpenScheme()
        {
            using (OpenFileDialog d = new OpenFileDialog
            {
                Filter = "Схема надёжности (*.rel)|*.rel"
            })
            {
                if (d.ShowDialog(this) != DialogResult.OK) return;
                try
                {
                    if (new FileInfo(d.FileName).Length > 1000000) throw new FormatException("Файл слишком большой.");
                    Scheme next = SchemeFile.Decode(File.ReadAllLines(d.FileName));
                    Remember();
                    board.S = next;
                    ResetSelection();
                    previousP = null;
                    RefreshState();
                    status.Text = "Схема открыта. Ctrl+Z вернёт предыдущую.";
                } catch (Exception ex)
                {
                    MessageBox.Show(this, "Проверьте файл схемы. " + ex.Message, "Не удалось открыть");
                }
            }
        }
        void ExportImage()
        {
            using (SaveFileDialog d = new SaveFileDialog
            {
                Filter = "Изображение PNG (*.png)|*.png", DefaultExt = "png", AddExtension = true, FileName = "Схема.png"
            })
            {
                if (d.ShowDialog(this) != DialogResult.OK) return;
                try
                {
                    board.ClearSelection();
                    using (Bitmap bmp = new Bitmap(board.Width, board.Height))
                    {
                        board.DrawToBitmap(bmp, new Rectangle(0, 0, bmp.Width, bmp.Height));
                        bmp.Save(d.FileName, System.Drawing.Imaging.ImageFormat.Png);
                    }
                    status.Text = "Изображение сохранено.";
                } catch (Exception ex)
                {
                    MessageBox.Show(this, ex.Message, "Не удалось сохранить картинку");
                }
            }
        }
        void ToggleDemo()
        {
            if (!board.Demo)
            {
                Calculation r = Engine.Calculate(board.S);
                if (!r.Path || r.Bypass || board.S.Blocks.Count == 0)
                {
                    status.Text = "Сначала соберите рабочую схему без обходного провода.";
                    return;
                }
                board.ClearSelection();
                board.Demo = true;
                board.Failed.Clear();
                foreach (Control c in toolbar.Controls) if (c != demoButton) c.Enabled = false;
                elements.Enabled = false;
                UpdateSelection();
                demoButton.Text = "Завершить проверку";
                UpdateDemo();
            } else
            {
                board.Demo = false;
                board.Failed.Clear();
                foreach (Control c in toolbar.Controls) c.Enabled = true;
                elements.Enabled = true;
                demoButton.Text = "Проверить отказ";
                previousP = null;
                RefreshState();
                status.Text = "Проверка завершена. Исходные P не менялись.";
            }
            board.Invalidate();
        }
        void UpdateDemo()
        {
            int mask = 0;
            for (int i = 0; i < board.S.Blocks.Count; i++) if (!board.Failed.Contains(board.S.Blocks[i].Id)) mask |= 1 << i;
            bool works = Engine.Connected(board.S, mask);
            liveLabel.Text = "Демонстрация отказов";
            result.ForeColor = works ? Color.SeaGreen : Color.Firebrick;
            result.Text = works ? "Работает" : "Отказ";
            prob.Text = "Отключено: " + board.Failed.Count;
            details.Text = "Нажмите на блок, чтобы отключить или восстановить его. Значения P не изменяются.";
            status.Text = "Режим проверки: нажимайте на блоки. Esc — выход.";
            FitResult();
        }
        void CopyBlock()
        {
            Block b = board.S.Blocks.FirstOrDefault(x => x.Id == board.Selected);
            if (b == null || board.S.Blocks.Count >= 7) return;
            PointF pos = new PointF(b.X + 140, b.Y);
            int n = board.S.Blocks.Count;
            double p = b.P;
            int angle = b.Angle;
            AddBlock(pos);
            if (board.S.Blocks.Count > n)
            {
                Block c = board.S.Blocks.First(x => x.Id == board.Selected);
                c.P = p;
                if (Board.Inside(c.X, c.Y, angle) && !Board.Overlaps(board.S, c.X, c.Y, c.Id, angle)) c.Angle = angle;
                RefreshState();
                status.Text = "Копия создана без проводов.";
            }
        }
        void AddParallel()
        {
            Block b = board.S.Blocks.FirstOrDefault(k => k.Id == board.Selected);
            if (b == null || board.S.Blocks.Count >= 7) return;
            double a = b.Angle * Math.PI / 180;
            Point ? chosen = null;
            foreach (int dist in new []
            {
                120, - 120, 160, - 160, 200, - 200
            })
            {
                int x = Board.Snap((float)(b.X - Math.Sin(a) * dist), 100, 780), y = Board.Snap((float)(b.Y + Math.Cos(a) * dist), 30, 450);
                if (Board.Inside(x, y, b.Angle) && !Board.Overlaps(board.S, x, y, - 1, b.Angle))
                {
                    chosen = new Point(x, y);
                    break;
                }
            }
            if (!chosen.HasValue)
            {
                status.Text = "Нет свободного места рядом. Передвиньте блоки и попробуйте ещё раз.";
                return;
            }
            Remember();
            int id = Enumerable.Range(1, 7).First(i => !board.S.Blocks.Any(k => k.Id == i));
            board.S.Blocks.Add(new Block(id, chosen.Value.X, chosen.Value.Y, b.P)
            {
                Angle = b.Angle
            });
            board.S.AddWire(board.ReserveAnchor(Scheme.L(b.Id)), Scheme.L(id));
            board.S.AddWire(board.ReserveAnchor(Scheme.R(b.Id)), Scheme.R(id));
            board.ConnectionLayout(Scheme.L(id), Scheme.R(id));
            board.Cancel();
            board.Selected = id;
            board.SelectedWire = - 1;
            board.SelectedNode = - 1;
            RefreshState();
            status.Text = "E" + id + " подключён параллельно E" + b.Id + ". Это резервный элемент.";
        }
        void InsertBlock()
        {
            int index = board.SelectedWire;
            if (index < 0 || index >= board.S.Wires.Count || board.S.Blocks.Count >= 7) return;
            Wire w = board.S.Wires[index];
            int angle;
            PointF p = board.WireMiddle(index, out angle);
            int x = Board.Snap(p.X, 110, 770), y = Board.Snap(p.Y, 65, 415);
            if (!Board.Inside(x, y, angle) || Board.Overlaps(board.S, x, y, - 1, angle))
            {
                status.Text = "На проводе мало места. Раздвиньте блоки или добавьте элемент вручную.";
                return;
            }
            Remember();
            int id = Enumerable.Range(1, 7).First(i => !board.S.Blocks.Any(k => k.Id == i));
            board.S.Blocks.Add(new Block(id, x, y, board.DefaultP)
            {
                Angle = angle
            });
            board.S.Wires.RemoveAt(index);
            board.S.AddWire(w.A, Scheme.L(id));
            board.S.AddWire(Scheme.R(id), w.B);
            board.S.Wires[board.S.Wires.Count - 2].Straight = w.Straight;
            board.S.Wires[board.S.Wires.Count - 1].Straight = w.Straight;
            board.Cancel();
            board.Selected = id;
            board.SelectedWire = - 1;
            board.SelectedNode = - 1;
            RefreshState();
            status.Text = "E" + id + " вставлен последовательно в выбранный провод.";
        }
        void Arrange()
        {
            if (board.S.Blocks.Count == 0) return;
            Remember();
            board.SmartLayout(true);
            board.ClearSelection();
            RefreshState();
            status.Text = "Узлы выровнены. Блоки, значения P и соединения сохранены. Ctrl+Z — отмена.";
        }
        void FitResult()
        {
            if (result == null || prob == null) return;
            FitLabel(result, 26);
            FitLabel(prob, 13);
        }
        void FitLabel(Label label, int start)
        {
            int size = start;
            while (size > 9)
            {
                using (Font font = Style.Font(size, true))
                {
                    if (TextRenderer.MeasureText(label.Text, font).Width <= label.ClientSize.Width - 5) break;
                }
                size--;
            }
            if (Math.Abs(label.Font.Size - size) > 0.1)
            {
                Font previous = label.Font;
                label.Font = Style.Font(size, true);
                previous.Dispose();
            }
        }
        void MenuFor(int id, int wire, Control host, Point pos)
        {
            if (id < 0 && wire < 0 && host != board) return;
            ContextMenuStrip menu = new ContextMenuStrip
            {
                Font = Style.Font(10)
            };
            if (id >= 0)
            {
                menu.Items.Add("Изменить надёжность E" + id, null, (s, e) => Edit(id));
                if (board.S.Blocks.Count < 7)
                {
                    menu.Items.Add("Копировать элемент", null, (s, e) => CopyBlock());
                    menu.Items.Add("Добавить параллельный элемент", null, (s, e) => AddParallel());
                }
                menu.Items.Add("Повернуть на 45° вправо (R)", null, (s, e) => board.RotateBlock(id, 45));
                menu.Items.Add("Повернуть на 45° влево (Shift+R)", null, (s, e) => board.RotateBlock(id, - 45));
                menu.Items.Add("Повернуть на 90°", null, (s, e) => board.RotateBlock(id, 90));
            } else if (wire >= 0)
            {
                if (board.S.Blocks.Count < 7) menu.Items.Add("Вставить элемент в провод", null, (s, e) => InsertBlock());
                menu.Items.Add("Создать узел ветвления здесь", null, (s, e) => board.BranchOnWire(wire, pos));
                menu.Items.Add("Прямой / диагональный провод", null, (s, e) => board.SetWireStyle(wire, true));
                menu.Items.Add("Автоматическая форма", null, (s, e) => board.SetWireStyle(wire, false));
                menu.Items.Add("Добавить точку изгиба", null, (s, e) => board.AddBend(wire, pos));
            } else if (board.SelectedNode < 0)
            {
                menu.Items.Add("Добавить соединительный узел", null, (s, e) => board.AddFreeNode(pos));
            }
            int nodeId = board.SelectedNode;
            if (id >= 0 || wire >= 0 || nodeId >= 16)
            {
                menu.Items.Add(new ToolStripSeparator());
                menu.Items.Add(id >= 0 ? "Удалить E" + id : wire >= 0 ? "Удалить провод" : "Удалить узел и его провода", null, (s, e) =>
                {
                    board.Selected = id;
                    board.SelectedWire = wire;
                    board.SelectedNode = nodeId;
                    Delete();
                });
            }
            menu.Closed += (s, e) =>
            {
                if (!IsDisposed) BeginInvoke(new Action(() => menu.Dispose()));
            };
            menu.Show(host, pos);
        }
        void Edit(int id)
        {
            Block b = board.S.Blocks.FirstOrDefault(x => x.Id == id);
            if (b == null) return;
            using (ParameterForm f = new ParameterForm(b))
            {
                if (f.ShowDialog(this) != DialogResult.OK) return;
                Remember();
                b.P = f.P;
                RefreshState();
                status.Text = "Параметры E" + id + " сохранены.";
            }
        }
        void Welcome()
        {
            using (Form f = new Form
            {
                Text = "Добро пожаловать!", StartPosition = FormStartPosition.CenterParent, ClientSize = new Size(650, 550), FormBorderStyle = FormBorderStyle.FixedDialog, MaximizeBox = false, MinimizeBox = false, BackColor = Color.White, Font = Style.Font(11)
            })
            {
                TableLayoutPanel layout = new TableLayoutPanel
                {
                    Dock = DockStyle.Fill, Padding = new Padding(24), RowCount = 3, ColumnCount = 1
                };
                layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 76));
                layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
                layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 46));
                f.Controls.Add(layout);
                Label h = Style.Label("Добро пожаловать в программу\r\n«Счётчик резервирующей надёжности»", 16, true);
                h.Dock = DockStyle.Fill;
                layout.Controls.Add(h, 0, 0);
                Label body = Style.Label("1. Нажмите + Элемент или перетащите его на поле.\r\n\r\n2. Потяните от круглого контакта к другому. Чтобы сделать ветку, отпустите провод на существующей линии.\r\n\r\n3. Передвигайте блоки свободно. Удерживайте Alt, чтобы отключить притяжение к соседним блокам. Выделите блок: сверху можно изменить P, повернуть, скопировать или добавить резервный блок параллельно.\r\n\r\n4. Надёжность справа обновляется сама. P = 0,9 — это 90%.\r\n\r\n5. Кнопка «Проверить отказ» позволяет отключать блоки и видеть, работает ли система. Повторное нажатие восстанавливает блок.\r\n\r\nCtrl+Z отменяет действие, Ctrl+Y возвращает его. ПКМ открывает дополнительные действия.", 11);
                body.Dock = DockStyle.Fill;
                body.TextAlign = ContentAlignment.TopLeft;
                layout.Controls.Add(body, 0, 1);
                Button ok = Style.Button("Начать работу", true);
                ok.Dock = DockStyle.Fill;
                ok.DialogResult = DialogResult.OK;
                layout.Controls.Add(ok, 0, 2);
                f.AcceptButton = ok;
                f.ShowDialog(this);
            }
        }
        void Remember()
        {
            history.Push(board.S.Copy());
            future.Clear();
            undo.Enabled = true;
            redo.Enabled = false;
        }
        void ResetSelection()
        {
            board.Cancel();
            board.Selected = - 1;
            board.SelectedWire = - 1;
            board.SelectedNode = - 1;
        }
        void Undo()
        {
            if (history.Count == 0) return;
            future.Push(board.S.Copy());
            board.S = history.Pop();
            ResetSelection();
            RefreshState();
            status.Text = "Последнее изменение отменено.";
        }
        void Redo()
        {
            if (future.Count == 0) return;
            history.Push(board.S.Copy());
            board.S = future.Pop();
            ResetSelection();
            RefreshState();
            status.Text = "Действие восстановлено.";
        }
        void AddBlock(PointF p)
        {
            if (board.S.Blocks.Count >= 7)
            {
                status.Text = "Максимум 7 элементов.";
                return;
            }
            int x = Board.Snap(p.X, 100, 780), y = Board.Snap(p.Y, 30, 450);
            if (Board.Overlaps(board.S, x, y, - 1))
            {
                var slots = from yy in Enumerable.Range(0, 6).Select(i => 40 + i * 80) from xx in Enumerable.Range(0, 5).Select(i => 160 + i * 140) where!Board.Overlaps(board.S, xx, yy, - 1) orderby Math.Abs(xx - x) + Math.Abs(yy - y) select new Point(xx, yy);
                Point point = slots.FirstOrDefault();
                if (point == Point.Empty)
                {
                    status.Text = "Освободите место на сетке.";
                    return;
                }
                x = Board.Snap(point.X, 100, 780);
                y = Board.Snap(point.Y, 30, 450);
                if (Board.Overlaps(board.S, x, y, - 1))
                {
                    status.Text = "Выберите свободное место.";
                    return;
                }
            }
            Remember();
            int id = Enumerable.Range(1, 7).First(i => !board.S.Blocks.Any(b => b.Id == i));
            board.Cancel();
            board.S.Blocks.Add(new Block(id, x, y, board.DefaultP));
            board.Selected = id;
            board.SelectedWire = - 1;
            board.SelectedNode = - 1;
            RefreshState();
            status.Text = "Добавлен E" + id + ". Соедините его круглые контакты с другими точками.";
        }
        void Delete()
        {
            if (board.Selected >= 0)
            {
                int id = board.Selected;
                Remember();
                board.S.Blocks.RemoveAll(b => b.Id == id);
                board.S.Wires.RemoveAll(w => w.A == Scheme.L(id) || w.A == Scheme.R(id) || w.B == Scheme.L(id) || w.B == Scheme.R(id));
            } else if (board.SelectedWire >= 0 && board.SelectedWire < board.S.Wires.Count)
            {
                Remember();
                board.S.Wires.RemoveAt(board.SelectedWire);
            } else if (board.SelectedNode >= 16)
            {
                Remember();
                board.S.RemoveNode(board.SelectedNode);
            } else return;
            ResetSelection();
            board.CleanupAfterDelete();
            RefreshState();
            status.Text = "Объект удалён. Ctrl+Z — вернуть.";
        }
        string F(double x)
        {
            return x.ToString("G12", CultureInfo.CurrentCulture);
        }
        void RefreshState()
        {
            count.Text = board.S.Blocks.Count + " / 7";
            add.Enabled = board.S.Blocks.Count < 7;
            undo.Enabled = history.Count > 0;
            redo.Enabled = future.Count > 0;
            refreshing = true;
            try
            {
                elements.Rows.Clear();
                foreach (Block b in board.S.Blocks.OrderBy(x => x.Id))
                {
                    int i = elements.Rows.Add("E" + b.Id, F(b.P), F(b.P * 100));
                    elements.Rows[i].Tag = b.Id;
                }
                elements.ClearSelection();
            } finally
            {
                refreshing = false;
            }
            UpdateSelection();
            if (live) UpdateResult();
            else
            {
                result.Text = "—";
                prob.Text = "P = —";
                details.Text = "Нажмите «Рассчитать», когда схема готова.";
            }
            FitResult();
            board.Invalidate();
        }
        void Calculate()
        {
            board.Cancel();
            live = true;
            liveLabel.Text = "Автоматический пересчёт включён";
            UpdateResult();
            status.Text = "Расчёт обновляется при изменении схемы.";
        }
        void UpdateResult()
        {
            result.ForeColor = Style.Teal;
            liveLabel.Text = "Автоматический расчёт";
            Calculation r = Engine.Calculate(board.S);
            if (board.S.Blocks.Count == 0 || !r.Path || r.Bypass)
            {
                result.Text = "—";
                prob.Text = "P = —";
                details.Text = board.S.Blocks.Count == 0 ? "Добавьте хотя бы один элемент." : r.Bypass ? "Уберите прямой провод в обход блоков." : "Нет пути от входа к выходу. Проверьте провода.";
                liveLabel.Text = board.S.Blocks.Count == 0 ? "Добавьте первый блок" : r.Bypass ? "Есть обходной провод" : "Соедините вход и выход";
                previousP = null;
                FitResult();
                return;
            }
            result.Text = F(r.P * 100) + " %";
            prob.Text = "P = " + F(r.P);
            double delta = previousP.HasValue ? (r.P - previousP.Value) * 100 : 0;
            if (!previousP.HasValue) details.Text = "Расчёт выполнен. Измените P любого блока.";
            else if (Math.Abs(delta) > 1e-12) details.Text = (delta > 0 ? "Надёжность выросла: +" : "Надёжность снизилась: −") + F(Math.Abs(delta)) + " п. п.";
            else if (!details.Text.StartsWith("Надёжность")) details.Text = "Надёжность не изменилась.";
            int used = 0;
            foreach (int m in r.Minimal) used |= m;
            int[] loose = board.S.Blocks.Where((b, i) => (used & (1 << i)) == 0).Select(b => b.Id).ToArray();
            liveLabel.Text = loose.Length == 0 ? "Схема готова · авторасчёт" : "Вне рабочих путей: " + string.Join(", ", loose.Select(i => "E" + i).ToArray());
            previousP = r.P;
            FitResult();
        }
        void Explain()
        {
            Calculation r = Engine.Calculate(board.S);
            string paths = string.Join("\r\n", r.Minimal.Select(m => string.Join(" + ", board.S.Blocks.Where((b, i) => (m & (1 << i)) != 0).Select(b => "E" + b.Id).ToArray())).ToArray());
            MessageBox.Show(this, "Последовательно: P = P1 × P2 × ...\r\nПараллельно: P = 1 − (1 − P1) × (1 − P2) × ...\r\n\r\nДля любой схемы программа перебирает все 2^n состояний, проверяет наличие пути через исправные элементы и складывает вероятности рабочих состояний. Отказы считаются независимыми. Провода идеальны.\r\n\r\nСостояний: " + r.Total + "\r\nМинимальные рабочие пути:\r\n" + (r.Bypass ? "Прямой обход" : !r.Path ? "Нет пути" : paths), "Метод расчёта", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
    }
    // Точка входа в графическое приложение.
    public static class Program
    {
        public static void Run()
        {
            System.Threading.Thread.CurrentThread.CurrentCulture = CultureInfo.GetCultureInfo("ru-RU");
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new MainForm());
        }
    }
}

'@
if (-not ('FriendlyReliability.Program' -as [type])) {
    Add-Type -TypeDefinition $source -Language CSharp -ReferencedAssemblies 'System.dll','System.Core.dll','System.Windows.Forms.dll','System.Drawing.dll'
}
if ($SelfTest) { [FriendlyReliability.Engine]::SelfTest(); [FriendlyReliability.Board]::GeometryTest() }
else { [FriendlyReliability.Program]::Run() }

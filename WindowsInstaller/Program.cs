using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Windows.Forms;
using System.Threading.Tasks;

internal static class Program {
    [STAThread]
    static void Main(string[] args) {
        if (args.Length == 1 && args[0] == "--self-test") {
            using (var a = Assembly.GetExecutingAssembly().GetManifestResourceStream("Astra.ipa"))
            using (var b = Assembly.GetExecutingAssembly().GetManifestResourceStream("iLoader.exe")) {
                Environment.Exit(a != null && a.ReadByte() == 80 && a.ReadByte() == 75 && b != null && b.ReadByte() == 77 && b.ReadByte() == 90 ? 0 : 1);
            }
            return;
        }
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new InstallerForm());
    }
}

internal sealed class InstallerForm : Form {
    readonly string folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AstraInstaller", "0.10");
    readonly Label status = new Label();
    readonly Button install = new Button();
    readonly Button open = new Button();
    readonly Button copy = new Button();
    readonly Color ink = Color.FromArgb(240,241,245);
    string IPA { get { return Path.Combine(folder,"AstraStudent-0.10.ipa"); } }
    public InstallerForm() {
        Text = "ASTRA Installer";
        ClientSize = new Size(560, 440);
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        BackColor = Color.FromArgb(16,17,21);
        ForeColor = ink;
        Font = new Font("Segoe UI",10);
        AddLabel("ASTRA", 24, 22, 500, 50, 27, FontStyle.Bold);
        AddLabel("iPhone installer   /   ASTRA 0.10", 26, 76, 510, 29, 12, FontStyle.Regular);
        AddLabel("1. Подключите разблокированный iPhone по USB и подтвердите доверие.\r\n2. Запустите встроенный официальный iLoader.\r\n3. В iLoader войдите в Apple ID, выберите Astra IPA и подтвердите установку.",26,118,505,100,11,FontStyle.Regular);
        Configure(install,"Подготовить установку",26,230,508,48);
        install.Click += async (sender,args) => await Prepare();
        Configure(open,"Открыть папку IPA",26,292,246,40);
        open.Click += (sender,args) => { try { Directory.CreateDirectory(folder); Process.Start("explorer.exe", "\"" + folder + "\""); } catch(Exception ex) { status.Text=ex.Message; } };
        Configure(copy,"Копировать путь к IPA",286,292,248,40);
        copy.Click += (sender,args) => { Clipboard.SetText(IPA); status.Text = "Путь скопирован. Вставьте его в окно выбора IPA в iLoader."; };
        open.Enabled=false; copy.Enabled=false;
        status.SetBounds(26,350,508,65);
        status.ForeColor=Color.FromArgb(177,181,195);
        status.Text="Встроены IPA и iLoader 2.3.1. Пароли Astra Installer не запрашивает. Драйвер Apple обязателен.";
        Controls.Add(status);
    }
    void AddLabel(string text,int x,int y,int w,int h,int size,FontStyle style) {
        var label=new Label { Text=text, ForeColor=ink, Font=new Font("Segoe UI",size,style) };
        label.SetBounds(x,y,w,h); Controls.Add(label);
    }
    void Configure(Button b,string text,int x,int y,int w,int h) {
        b.Text=text; b.SetBounds(x,y,w,h); b.FlatStyle=FlatStyle.Flat;
        b.BackColor=Color.FromArgb(40,42,51); b.ForeColor=ink;
        b.FlatAppearance.BorderColor=Color.FromArgb(72,75,89);
        Controls.Add(b);
    }
    static void Extract(string name,string dest) {
        using(var stream=Assembly.GetExecutingAssembly().GetManifestResourceStream(name)) {
            if(stream==null) throw new InvalidDataException("Missing embedded file: "+name);
            using(var file=File.Create(dest)) stream.CopyTo(file);
        }
    }
    async Task Prepare() {
        if (MessageBox.Show("Будет извлечён Astra IPA и запущен оригинальный установщик iLoader 2.3.1 (nab138/iloader). Продолжить?","ASTRA",MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes) return;
        install.Enabled=false;
        try {
            status.Text="Извлекаем встроенные файлы...";
            string setup=Path.Combine(folder,"iloader-windows-x64.exe");
            await Task.Run(() => {
                Directory.CreateDirectory(folder);
                Extract("Astra.ipa",IPA);
                Extract("iLoader.exe",setup);
                using(var sha=SHA256.Create()) using(var fs=File.OpenRead(setup)) {
                    string actual=BitConverter.ToString(sha.ComputeHash(fs)).Replace("-","").ToLowerInvariant();
                    if(actual!="e9b12b42c6669946d60d0faf286ec054c992836f393291a2743b20d6ffffbf23") throw new InvalidDataException("iLoader SHA-256 mismatch.");
                }
            });
            open.Enabled=true;copy.Enabled=true;
            status.Text="IPA готов. Завершите установку iLoader. Затем откройте IPA в iLoader и выполните подпись.";
            Process.Start(new ProcessStartInfo(setup){UseShellExecute=true});
            Process.Start("explorer.exe","\"" + folder + "\"");
        } catch(Exception ex) { status.Text="Ошибка: "+ex.Message; }
        finally { install.Enabled=true; }
    }
}

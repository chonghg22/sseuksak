using System.Windows;
using System.Windows.Controls;
using Sweeply.Core;
using static Sweeply.Ui.Uninstall.Ui;

namespace Sweeply.Ui.Uninstall;

internal static class LeftoverText
{
    public const string Shield = "";

    public static string KindGlyph(LeftoverKind k) => k switch
    {
        LeftoverKind.folder => "",
        LeftoverKind.file => "",
        LeftoverKind.shortcut => "",
        _ => "",
    };

    public static Border AdminTag(string text = "관리자 필요", double size = 11) =>
        Wrap(H(Glyph(Shield, size).M(0, 0, 4, 0), new TextBlock { Text = text, Style = S("TagText") }), "caution");
}

/// <summary>② 남은 흔적 목록 — 확신도별 묶음. 관리자 영역도 고를 수 있고(기본 해제), 고른 것만 UAC 도우미가 처리한다.</summary>
internal sealed class LeftoversView : UserControl
{
    public LeftoversView(UninstallViewModel vm)
    {
        var scan = vm.Scan!;
        var app = vm.Target!;
        var page = new DockPanel { Margin = new Thickness(36, 28, 36, 20) };
        var top = V(Header("앱 제거", $"남은 흔적 찾기 끝 · {Math.Max(1, (int)Math.Round(scan.Elapsed.TotalSeconds))}초 걸렸어요 · 찾기는 아무것도 지우지 않아요",
            Btn("다시 찾기", "", click: () => _ = vm.ScanAsync())), AppsUninstallPage.Stepper(1));
        DockPanel.SetDock(top, Dock.Top);
        page.Children.Add(top);

        var sel = vm.SelectedItems.ToList();
        int files = sel.Count(t => !t.IsRegistry);
        int regs = sel.Count(t => t.IsRegistry);
        int admin = sel.Count(t => t.RequiresAdmin);
        var summary = H(T($"{sel.Count}개 고름 · {Bytes(vm.SelectedBytes)}", "BodyStrong").VCenter(),
            T($"   파일 {files}개 → 휴지통 · 레지스트리 키 {regs}개 → .reg 백업 후 삭제", "Secondary").VCenter());
        if (admin > 0) summary.Children.Add(LeftoverText.AdminTag($"관리자 필요 {admin}개").M(12, 0, 0, 0));
        var go = Btn("정리하기…", admin > 0 ? LeftoverText.Shield : null, accent: true, enabled: sel.Count > 0, click: vm.AskClean);
        var bottom = Card(Row(null, summary, H(Btn("건너뛰기", click: () => _ = vm.BackToListAsync()).M(0, 0, 8, 0), go), 0), new Thickness(16, 10, 12, 10)).M(0, 12, 0, 0);
        DockPanel.SetDock(bottom, Dock.Bottom);
        page.Children.Add(bottom);

        var list = new StackPanel();
        list.Children.Add(Card(Row(Glyph("", 20, "SystemFillColorSuccessBrush").M(4, 0, 0, 0),
            V(T($"{AppNames.CleanName(app.Name)}을(를) 제거했어요", "BodyStrong"),
              T("제거 프로그램이 끝났고 앱 목록에서 사라졌어요. 이름 · 게시자 · 설치 경로 · 제품 코드로 남은 흔적을 찾았어요.", "Secondary").Also(t => t.TextWrapping = TextWrapping.Wrap).M(0, 2, 0, 0)), null)));

        if (scan.Items.Count == 0)
            list.Children.Add(InfoBar("남은 흔적이 없어요.", "제거 프로그램이 깔끔하게 지웠어요. ‘건너뛰기’를 누르면 앱 목록으로 돌아가요.", "success").M(0, 12, 0, 0));

        Group(vm, list, "정확히 일치", "기본으로 골랐어요 · 이 앱만 쓰는 곳",
            scan.Items.Where(i => !i.RequiresAdmin && i.Confidence == LeftoverConfidence.exact), "exact");
        Group(vm, list, "관리자 권한 필요", "기본으로 고르지 않았어요 · 고른 것만, 정리할 때 Windows가 권한을 물은 뒤 별도 도우미가 같은 규칙(휴지통 · .reg 백업)으로 정리해요",
            scan.Items.Where(i => i.RequiresAdmin), "admin");
        Group(vm, list, "이름만 비슷", "기본으로 고르지 않았어요 · 다른 앱의 것일 수 있어 직접 확인하세요",
            scan.Items.Where(i => !i.RequiresAdmin && i.Confidence == LeftoverConfidence.nameOnly), "similar");
        Group(vm, list, "다른 앱과 함께 쓰는 곳", "기본으로 고르지 않았어요 · 지우면 같은 게시자의 다른 앱이 망가질 수 있어요",
            scan.Items.Where(i => !i.RequiresAdmin && i.Confidence == LeftoverConfidence.shared), "shared");
        if (scan.Skipped.Count > 0)
        {
            list.Children.Add(V(H(T("건너뜀", "BodyStrong"), T($"  {scan.Skipped.Count}개", "Secondary").VCenter()),
                T("안전 규칙상 들어가지 않은 곳(정션 · 동기화 폴더 · 다른 앱 것 등)", "Secondary").M(0, 2, 0, 0)).M(2, 18, 0, 8));
            var card = new StackPanel();
            for (int i = 0; i < scan.Skipped.Count; i++)
            {
                var s = scan.Skipped[i];
                var row = Row(Glyph("", 14, "TextFillColorSecondaryBrush").Also(g => g.Width = 20),
                    V(T(s.Display, "Body").Also(x => { x.TextWrapping = TextWrapping.NoWrap; x.TextTrimming = TextTrimming.CharacterEllipsis; }),
                      T(s.Reason, "Secondary")).VCenter(), null, 12);
                row.Margin = new Thickness(16, 8, 16, 8);
                row.Opacity = 0.85;
                card.Children.Add(row);
                if (i < scan.Skipped.Count - 1) card.Children.Add(Divider());
            }
            list.Children.Add(Card(card, new Thickness(0, 4, 0, 4)));
        }
        page.Children.Add(Scroll(list));
        Content = page;
    }

    private static void Group(UninstallViewModel vm, StackPanel list, string title, string sub, IEnumerable<LeftoverItem> source, string kind)
    {
        var items = source.ToList();
        if (items.Count == 0) return;
        var head = H(T(title, "BodyStrong"), T($"  {items.Count}개", "Secondary").VCenter());
        if (kind == "exact") head.Children.Add(Tag("기본 선택", "success"));
        if (kind == "shared") head.Children.Add(Tag("주의"));
        if (kind == "admin") head.Children.Add(LeftoverText.AdminTag(size: 12));
        list.Children.Add(V(head, T(sub, "Secondary").Also(t => t.TextWrapping = TextWrapping.Wrap).M(0, 2, 0, 0)).M(2, 18, 0, 8));

        var card = new StackPanel();
        for (int i = 0; i < items.Count; i++)
        {
            var t = items[i];
            bool on = vm.Selection.Contains(t.Id);
            var check = new CheckBox { IsChecked = on, VerticalAlignment = VerticalAlignment.Center, MinWidth = 0, Padding = new Thickness(0) };
            check.Click += (_, _) => vm.Toggle(t.Id, check.IsChecked == true);
            System.Windows.Automation.AutomationProperties.SetName(check, t.Display);
            var name = H(Glyph(LeftoverText.KindGlyph(t.Kind), 14, "TextFillColorSecondaryBrush").M(0, 0, 8, 0),
                T(t.Display, "Body").Also(x => { x.TextWrapping = TextWrapping.NoWrap; x.TextTrimming = TextTrimming.CharacterEllipsis; x.MaxWidth = 620; }));
            if (t.IsRegistry) name.Children.Add(Tag("레지스트리", "neutral"));
            if (t.RequiresAdmin) name.Children.Add(LeftoverText.AdminTag());
            var detail = H(T(t.Confidence == LeftoverConfidence.shared && t.RequiresAdmin ? t.Reason + " · 함께 쓰는 곳" : t.Reason, "Secondary"));
            if (t.Warning is not null)
                detail.Children.Add(H(Glyph("", 12, "SystemFillColorCautionBrush").M(10, 0, 4, 0), T(t.Warning, "Secondary").Fg("SystemFillColorCautionBrush")));
            var right = T(t.IsRegistry ? "" : Bytes(t.Size), "SizeText", 13).Fg(on ? "TextFillColorPrimaryBrush" : "TextFillColorSecondaryBrush");
            var row = Row(check, V(name, detail.M(22, 1, 0, 0)).VCenter(), right, 12);
            row.Margin = new Thickness(16, 8, 16, 8);
            card.Children.Add(row);
            if (i < items.Count - 1) card.Children.Add(Divider());
        }
        list.Children.Add(Card(card, new Thickness(0, 4, 0, 4)));
    }
}

/// <summary>③ 정리 전 확인. 기본 단추는 '정리하기'(Enter). 관리자 항목이 있으면 방패 안내, 이름만 비슷 · 함께 쓰는 곳을 골랐으면 경고.</summary>
internal sealed class LeftoversConfirmDialog : UserControl
{
    public LeftoversConfirmDialog(UninstallViewModel vm)
    {
        var app = vm.Target!;
        var sel = vm.SelectedItems.ToList();
        var user = sel.Where(t => !t.RequiresAdmin).ToList();
        var admin = sel.Where(t => t.RequiresAdmin).ToList();
        var folders = user.Where(t => t.Kind is LeftoverKind.folder or LeftoverKind.file).ToList();
        var links = user.Where(t => t.Kind == LeftoverKind.shortcut).ToList();
        var regs = user.Where(t => t.IsRegistry).ToList();
        var risky = sel.Where(t => t.Confidence != LeftoverConfidence.exact || t.Warning is not null).ToList();

        var body = new StackPanel { Margin = new Thickness(24, 24, 24, 20) };
        body.Children.Add(T($"{AppNames.CleanName(app.Name)}의 남은 흔적 {sel.Count}개를 정리할까요?", "Subtitle").Also(t => t.TextWrapping = TextWrapping.Wrap).M(0, 0, 0, 6));
        body.Children.Add(T("모두 되돌릴 수 있게 정리해요. 고르지 않은 곳(이름만 비슷 · 함께 쓰는 곳 등)은 그대로 둬요.", "Body").Fg("TextFillColorSecondaryBrush").M(0, 0, 0, 14));

        var table = new StackPanel();
        void Line(StackPanel into, string glyph, string what, string count, Border where, string size, bool normalWeight = false)
        {
            where.Margin = new Thickness(0, 0, 16, 0);
            var s = T(size, "SizeText"); s.MinWidth = 72;
            var label = T(what, "BodyStrong").Also(x => { if (normalWeight) { x.FontWeight = FontWeights.Normal; x.MaxWidth = 300; } });
            var r = Row(null, H(Glyph(glyph, 16).M(0, 0, 12, 0), label, T("  " + count, "Secondary").VCenter()), H(where, s), 0);
            r.Margin = new Thickness(14, 9, 14, 9);
            into.Children.Add(r);
            into.Children.Add(Divider());
        }
        if (folders.Count > 0) Line(table, "", "폴더 · 파일", $"{folders.Count}개", Tag("휴지통으로", "neutral"), Bytes(folders.Sum(f => f.Size)));
        if (links.Count > 0) Line(table, "", "바로가기", $"{links.Count}개", Tag("휴지통으로", "neutral"), Bytes(links.Sum(f => f.Size)));
        if (regs.Count > 0) Line(table, "", "레지스트리 키", $"{regs.Count}개", Tag(".reg 백업 후 삭제", "neutral"), "—");
        if (admin.Count > 0)
        {
            var adminHead = Row(Glyph(LeftoverText.Shield, 16, "SystemFillColorCautionBrush"),
                T($"관리자 권한이 필요한 {admin.Count}개 — 정리하면 Windows가 권한을 물어요", "BodyStrong").VCenter(), null, 12);
            adminHead.Margin = new Thickness(14, 10, 14, 6);
            var box = new StackPanel();
            foreach (var a in admin)
                Line(box, LeftoverText.KindGlyph(a.Kind), a.Display, "", Tag(a.IsRegistry ? ".reg 백업 후 삭제" : "휴지통으로", "neutral"), a.IsRegistry ? "—" : Bytes(a.Size), normalWeight: true);
            table.Children.Add(new Border { Child = V(adminHead, box) }.Bg("SystemFillColorCautionBackgroundBrush"));
        }
        var total = Row(null, T("모두 합쳐", "BodyStrong"), T(Bytes(sel.Where(t => !t.IsRegistry).Sum(t => t.Size)), "SizeText", 16), 0);
        total.Margin = new Thickness(14, 10, 14, 10);
        table.Children.Add(total);
        body.Children.Add(new Border { Child = table, CornerRadius = new CornerRadius(6), BorderThickness = new Thickness(1), ClipToBounds = true }
            .Bg("CardBackgroundFillColorDefaultBrush").Also(b => b.SetResourceReference(Border.BorderBrushProperty, "CardStrokeColorDefaultBrush")).M(0, 0, 0, 12));

        if (risky.Count > 0)
            body.Children.Add(InfoBar($"확실하지 않은 곳 {risky.Count}개를 골랐어요.",
                string.Join(" · ", risky.Take(3).Select(r => r.Display)) + (risky.Count > 3 ? " …" : "") + " — 이름만 비슷하거나 다른 앱과 함께 쓰는 곳이라 다른 앱의 것일 수 있어요.", "caution"));

        if (regs.Count > 0 || admin.Any(a => a.IsRegistry))
        {
            body.Children.Add(T("레지스트리 백업 위치", "Secondary"));
            body.Children.Add(Code(BackupHint(vm, app)).M(0, 4, 0, 12));
        }
        body.Children.Add(InfoBar("", "파일 · 바로가기는 휴지통으로 옮겨요. 공간은 휴지통을 비워야 생겨요. 레지스트리 키는 .reg로 백업한 뒤 지우고, 백업에 실패하면 그 키는 지우지 않아요.", "neutral"));
        if (admin.Count > 0)
            body.Children.Add(InfoBar("", "관리자 항목은 Sweeply 본체가 아니라 잠깐 뜨는 별도 도우미가 정리해요. 권한 요청을 거절하면 그 항목만 건너뛰어요.", "neutral"));

        var ok = Btn("정리하기", admin.Count > 0 ? LeftoverText.Shield : null, accent: true, click: () => _ = vm.ConfirmCleanAsync());
        ok.IsDefault = true; // 앱 안의 정리 전 확인 창은 기본 단추가 '정리하기'(확정된 결정)
        var cancel = Btn("취소", click: vm.CloseDialog);
        cancel.IsCancel = true;
        Content = AppsUninstallPage.DialogFrame(body, ok, cancel, 640);
    }

    private static string BackupHint(UninstallViewModel vm, AppEntry app)
    {
        string name = new(app.Name.Select(c => System.IO.Path.GetInvalidFileNameChars().Contains(c) ? '_' : c).ToArray());
        return $@"%LOCALAPPDATA%\Sweeply\백업\레지스트리\{DateTime.Now:yyyy-MM-dd HH-mm-ss} {name}.reg";
    }
}

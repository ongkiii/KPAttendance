using System.Collections;
using System.Collections.Specialized;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using KPAttendance.Windows.ViewModels;

namespace KPAttendance.Windows.Controls;

public enum ChartKind
{
    DailyHours,
    InOutSpan,
    DailyDelta
}

public partial class SimpleChartCanvas : UserControl
{
    public static readonly DependencyProperty ItemsSourceProperty = DependencyProperty.Register(
        nameof(ItemsSource),
        typeof(IEnumerable),
        typeof(SimpleChartCanvas),
        new PropertyMetadata(null, OnItemsSourceChanged));

    public static readonly DependencyProperty KindProperty = DependencyProperty.Register(
        nameof(Kind),
        typeof(ChartKind),
        typeof(SimpleChartCanvas),
        new PropertyMetadata(ChartKind.DailyHours, OnDataChanged));

    public static readonly DependencyProperty WeekdayGoalHoursProperty = DependencyProperty.Register(
        nameof(WeekdayGoalHours),
        typeof(double),
        typeof(SimpleChartCanvas),
        new PropertyMetadata(7.0, OnDataChanged));

    public static readonly DependencyProperty SaturdayGoalHoursProperty = DependencyProperty.Register(
        nameof(SaturdayGoalHours),
        typeof(double),
        typeof(SimpleChartCanvas),
        new PropertyMetadata(4.0, OnDataChanged));

    public static readonly DependencyProperty EmptyMessageProperty = DependencyProperty.Register(
        nameof(EmptyMessage),
        typeof(string),
        typeof(SimpleChartCanvas),
        new PropertyMetadata("No records available.", OnDataChanged));

    private INotifyCollectionChanged? _subscribedCollection;

    public IEnumerable? ItemsSource
    {
        get => (IEnumerable?)GetValue(ItemsSourceProperty);
        set => SetValue(ItemsSourceProperty, value);
    }

    public ChartKind Kind
    {
        get => (ChartKind)GetValue(KindProperty);
        set => SetValue(KindProperty, value);
    }

    public double WeekdayGoalHours
    {
        get => (double)GetValue(WeekdayGoalHoursProperty);
        set => SetValue(WeekdayGoalHoursProperty, value);
    }

    public double SaturdayGoalHours
    {
        get => (double)GetValue(SaturdayGoalHoursProperty);
        set => SetValue(SaturdayGoalHoursProperty, value);
    }

    public string EmptyMessage
    {
        get => (string)GetValue(EmptyMessageProperty);
        set => SetValue(EmptyMessageProperty, value);
    }

    public SimpleChartCanvas()
    {
        InitializeComponent();
        SizeChanged += (_, _) => Redraw();
        Loaded += (_, _) => Redraw();
    }

    private static void OnItemsSourceChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is not SimpleChartCanvas chart) return;
        if (chart._subscribedCollection is not null)
        {
            chart._subscribedCollection.CollectionChanged -= chart.OnCollectionChanged;
            chart._subscribedCollection = null;
        }
        if (e.NewValue is INotifyCollectionChanged col)
        {
            chart._subscribedCollection = col;
            col.CollectionChanged += chart.OnCollectionChanged;
        }
        chart.Redraw();
    }

    private static void OnDataChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is SimpleChartCanvas chart) chart.Redraw();
    }

    private void OnCollectionChanged(object? sender, NotifyCollectionChangedEventArgs e) => Redraw();

    private void Redraw()
    {
        PlotCanvas.Children.Clear();
        double w = ActualWidth;
        double h = ActualHeight;
        if (w <= 40 || h <= 40) return;

        var rawItems = ItemsSource?.Cast<object>().ToList() ?? [];
        if (rawItems.Count == 0)
        {
            EmptyLabel.Text = EmptyMessage;
            EmptyLabel.Visibility = Visibility.Visible;
            return;
        }

        EmptyLabel.Visibility = Visibility.Collapsed;

        switch (Kind)
        {
            case ChartKind.DailyHours:
                DrawDailyHours(rawItems.OfType<DailyHoursBarItem>().ToList(), w, h);
                break;
            case ChartKind.InOutSpan:
                DrawInOutSpan(rawItems.OfType<InOutSpanItem>().ToList(), w, h);
                break;
            case ChartKind.DailyDelta:
                DrawDailyDelta(rawItems.OfType<DeltaBarItem>().ToList(), w, h);
                break;
        }
    }

    private void DrawDailyHours(List<DailyHoursBarItem> items, double w, double h)
    {
        if (items.Count == 0) { EmptyLabel.Visibility = Visibility.Visible; return; }
        double leftPad = 42, rightPad = 12, topPad = 20, bottomPad = 28;
        double plotW = Math.Max(20, w - leftPad - rightPad);
        double plotH = Math.Max(20, h - topPad - bottomPad);

        double maxHours = Math.Max(10.0, Math.Max(WeekdayGoalHours + 1, items.Max(i => i.Hours) + 1));

        for (int tick = 0; tick <= (int)Math.Ceiling(maxHours); tick += 2)
        {
            double y = topPad + plotH * (1.0 - tick / maxHours);
            AddGridLine(leftPad, w - rightPad, y, $"{tick}h");
        }

        DrawDashedLine(leftPad, w - rightPad, topPad + plotH * (1.0 - WeekdayGoalHours / maxHours), Color.FromArgb(140, 100, 116, 139));
        DrawDashedLine(leftPad, w - rightPad, topPad + plotH * (1.0 - SaturdayGoalHours / maxHours), Color.FromArgb(140, 115, 133, 199));

        double slotW = plotW / items.Count;
        double barW = Math.Clamp(slotW * 0.56, 8, 36);

        for (int i = 0; i < items.Count; i++)
        {
            var item = items[i];
            double centerX = leftPad + slotW * i + slotW / 2.0;
            double barH = Math.Max(2, plotH * (item.Hours / maxHours));
            double topY = topPad + plotH - barH;

            var rect = new Border
            {
                Width = barW,
                Height = barH,
                Background = item.BarBrush,
                CornerRadius = new CornerRadius(5, 5, 2, 2),
                ToolTip = $"{item.ShortDate}: {item.Hours:0.0}h (target {item.TargetHours:0.0}h)"
            };
            Canvas.SetLeft(rect, centerX - barW / 2.0);
            Canvas.SetTop(rect, topY);
            PlotCanvas.Children.Add(rect);

            if (!string.IsNullOrEmpty(item.HoursLabel))
            {
                AddCenteredLabel(item.HoursLabel, centerX, Math.Max(0, topY - 16), 9.5, Color.FromRgb(100, 116, 139));
            }

            if (item.TargetHours > 0)
            {
                double ty = topPad + plotH * (1.0 - item.TargetHours / maxHours);
                var diamond = new Rectangle
                {
                    Width = 7,
                    Height = 7,
                    Fill = UiPalette.FrozenBrush(Color.FromArgb(180, 15, 23, 42)),
                    RenderTransformOrigin = new Point(0.5, 0.5),
                    RenderTransform = new RotateTransform(45)
                };
                Canvas.SetLeft(diamond, centerX - 3.5);
                Canvas.SetTop(diamond, ty - 3.5);
                PlotCanvas.Children.Add(diamond);
            }

            if (items.Count <= 10 || i % 2 == 0 || i == items.Count - 1)
            {
                AddCenteredLabel(ShortXLabel(item.ShortDate), centerX, topPad + plotH + 6, 9.5, Color.FromRgb(100, 116, 139));
            }
        }
    }

    private void DrawInOutSpan(List<InOutSpanItem> items, double w, double h)
    {
        if (items.Count == 0) { EmptyLabel.Visibility = Visibility.Visible; return; }
        double leftPad = 46, rightPad = 12, topPad = 16, bottomPad = 28;
        double plotW = Math.Max(20, w - leftPad - rightPad);
        double plotH = Math.Max(20, h - topPad - bottomPad);
        const double minH = 6.0;
        const double maxH = 22.0;

        for (int hr = 6; hr <= 22; hr += 2)
        {
            double y = topPad + plotH * (1.0 - (hr - minH) / (maxH - minH));
            AddGridLine(leftPad, w - rightPad, y, $"{hr:00}:00");
        }

        double slotW = plotW / items.Count;
        double barW = Math.Clamp(slotW * 0.52, 6, 26);

        for (int i = 0; i < items.Count; i++)
        {
            var item = items[i];
            double centerX = leftPad + slotW * i + slotW / 2.0;
            double clampedEnd = Math.Clamp(item.EndHour, minH, maxH);
            double clampedStart = Math.Clamp(item.StartHour, minH, maxH);
            double yTop = topPad + plotH * (1.0 - (clampedEnd - minH) / (maxH - minH));
            double yBottom = topPad + plotH * (1.0 - (clampedStart - minH) / (maxH - minH));
            double height = Math.Max(4, yBottom - yTop);

            var rect = new Border
            {
                Width = barW,
                Height = height,
                Background = item.BarBrush,
                CornerRadius = new CornerRadius(4),
                ToolTip = item.TooltipText
            };
            Canvas.SetLeft(rect, centerX - barW / 2.0);
            Canvas.SetTop(rect, yTop);
            PlotCanvas.Children.Add(rect);

            if (items.Count <= 12 || i % 2 == 0 || i == items.Count - 1)
            {
                AddCenteredLabel(ShortXLabel(item.ShortDate), centerX, topPad + plotH + 6, 9.5, Color.FromRgb(100, 116, 139));
            }
        }
    }

    private void DrawDailyDelta(List<DeltaBarItem> items, double w, double h)
    {
        if (items.Count == 0) { EmptyLabel.Visibility = Visibility.Visible; return; }
        double leftPad = 46, rightPad = 12, topPad = 16, bottomPad = 28;
        double plotW = Math.Max(20, w - leftPad - rightPad);
        double plotH = Math.Max(20, h - topPad - bottomPad);

        double maxAbs = Math.Max(1.5, items.Max(i => Math.Abs(i.DeltaHours)) + 0.5);
        double zeroY = topPad + plotH * 0.5;

        AddGridLine(leftPad, w - rightPad, topPad, $"+{maxAbs:0.0}h");
        AddGridLine(leftPad, w - rightPad, zeroY, "0h", bold: true);
        AddGridLine(leftPad, w - rightPad, topPad + plotH, $"-{maxAbs:0.0}h");

        double slotW = plotW / items.Count;
        double barW = Math.Clamp(slotW * 0.54, 6, 26);

        for (int i = 0; i < items.Count; i++)
        {
            var item = items[i];
            double centerX = leftPad + slotW * i + slotW / 2.0;
            double barH = Math.Max(2, (Math.Abs(item.DeltaHours) / maxAbs) * (plotH * 0.5));
            double topY = item.DeltaHours >= 0 ? zeroY - barH : zeroY;

            var rect = new Border
            {
                Width = barW,
                Height = barH,
                Background = item.BarBrush,
                CornerRadius = new CornerRadius(3),
                ToolTip = item.TooltipText
            };
            Canvas.SetLeft(rect, centerX - barW / 2.0);
            Canvas.SetTop(rect, topY);
            PlotCanvas.Children.Add(rect);

            if (items.Count <= 12 || i % 2 == 0 || i == items.Count - 1)
            {
                AddCenteredLabel(ShortXLabel(item.ShortDate), centerX, topPad + plotH + 6, 9.5, Color.FromRgb(100, 116, 139));
            }
        }
    }

    private void AddGridLine(double x1, double x2, double y, string label, bool bold = false)
    {
        var line = new Line
        {
            X1 = x1,
            X2 = x2,
            Y1 = y,
            Y2 = y,
            Stroke = UiPalette.FrozenBrush(bold ? Color.FromArgb(110, 100, 116, 139) : Color.FromArgb(35, 100, 116, 139)),
            StrokeThickness = bold ? 1.3 : 1.0
        };
        PlotCanvas.Children.Add(line);

        var tb = new TextBlock
        {
            Text = label,
            FontSize = 9.5,
            Foreground = UiPalette.FrozenBrush(Color.FromRgb(110, 119, 138)),
            TextAlignment = TextAlignment.Right,
            Width = x1 - 6
        };
        Canvas.SetLeft(tb, 0);
        Canvas.SetTop(tb, y - 7);
        PlotCanvas.Children.Add(tb);
    }

    private void DrawDashedLine(double x1, double x2, double y, Color color)
    {
        var line = new Line
        {
            X1 = x1,
            X2 = x2,
            Y1 = y,
            Y2 = y,
            Stroke = UiPalette.FrozenBrush(color),
            StrokeThickness = 1.1,
            StrokeDashArray = [4, 4]
        };
        PlotCanvas.Children.Add(line);
    }

    private void AddCenteredLabel(string text, double centerX, double topY, double size, Color color)
    {
        var tb = new TextBlock
        {
            Text = text,
            FontSize = size,
            Foreground = UiPalette.FrozenBrush(color),
            TextAlignment = TextAlignment.Center,
            Width = 52
        };
        Canvas.SetLeft(tb, centerX - 26);
        Canvas.SetTop(tb, topY);
        PlotCanvas.Children.Add(tb);
    }

    private static string ShortXLabel(string shortDate)
    {
        // "Sat, 5 Dec" -> "5 Dec"
        int idx = shortDate.IndexOf(',');
        return idx >= 0 && idx + 2 < shortDate.Length ? shortDate[(idx + 2)..] : shortDate;
    }
}

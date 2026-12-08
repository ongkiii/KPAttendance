using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace KPAttendance.Windows.Controls;

public partial class CircularProgressRing : UserControl
{
    public static readonly DependencyProperty ProgressProperty = DependencyProperty.Register(
        nameof(Progress),
        typeof(double),
        typeof(CircularProgressRing),
        new PropertyMetadata(0.0, OnVisualChanged));

    public static readonly DependencyProperty StrokeThicknessProperty = DependencyProperty.Register(
        nameof(StrokeThickness),
        typeof(double),
        typeof(CircularProgressRing),
        new PropertyMetadata(9.0, OnVisualChanged));

    public static readonly DependencyProperty RingBrushProperty = DependencyProperty.Register(
        nameof(RingBrush),
        typeof(Brush),
        typeof(CircularProgressRing),
        new PropertyMetadata(Brushes.DodgerBlue, OnVisualChanged));

    public double Progress
    {
        get => (double)GetValue(ProgressProperty);
        set => SetValue(ProgressProperty, value);
    }

    public double StrokeThickness
    {
        get => (double)GetValue(StrokeThicknessProperty);
        set => SetValue(StrokeThicknessProperty, value);
    }

    public Brush RingBrush
    {
        get => (Brush)GetValue(RingBrushProperty);
        set => SetValue(RingBrushProperty, value);
    }

    public CircularProgressRing()
    {
        InitializeComponent();
        SizeChanged += (_, _) => Redraw();
        Loaded += (_, _) => Redraw();
    }

    private static void OnVisualChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is CircularProgressRing ring) ring.Redraw();
    }

    private void Redraw()
    {
        double w = ActualWidth > 0 ? ActualWidth : Width;
        double h = ActualHeight > 0 ? ActualHeight : Height;
        if (double.IsNaN(w) || double.IsNaN(h) || w <= 2 || h <= 2) return;

        double thickness = Math.Max(2, StrokeThickness);
        double diameter = Math.Min(w, h) - thickness;
        if (diameter <= 2) return;

        double radius = diameter / 2.0;
        double cx = w / 2.0;
        double cy = h / 2.0;

        TrackEllipse.Width = w;
        TrackEllipse.Height = h;
        TrackEllipse.StrokeThickness = thickness;

        FullEllipse.Width = w;
        FullEllipse.Height = h;
        FullEllipse.StrokeThickness = thickness;
        FullEllipse.Stroke = RingBrush;

        ProgressArc.StrokeThickness = thickness;
        ProgressArc.Stroke = RingBrush;

        double clamped = Math.Clamp(Progress, 0.0, 1.0);
        if (clamped <= 0.001)
        {
            FullEllipse.Visibility = Visibility.Collapsed;
            ProgressArc.Visibility = Visibility.Collapsed;
            return;
        }

        if (clamped >= 0.999)
        {
            FullEllipse.Visibility = Visibility.Visible;
            ProgressArc.Visibility = Visibility.Collapsed;
            return;
        }

        FullEllipse.Visibility = Visibility.Collapsed;
        ProgressArc.Visibility = Visibility.Visible;

        double startAngleRad = -Math.PI / 2.0;
        double sweepAngleRad = clamped * 2.0 * Math.PI;
        double endAngleRad = startAngleRad + sweepAngleRad;

        var startPt = new Point(cx + radius * Math.Cos(startAngleRad), cy + radius * Math.Sin(startAngleRad));
        var endPt = new Point(cx + radius * Math.Cos(endAngleRad), cy + radius * Math.Sin(endAngleRad));

        var segment = new ArcSegment(
            endPt,
            new Size(radius, radius),
            rotationAngle: 0,
            isLargeArc: clamped > 0.5,
            sweepDirection: SweepDirection.Clockwise,
            isStroked: true);

        var figure = new PathFigure(startPt, [segment], closed: false);
        var geometry = new PathGeometry([figure]);
        geometry.Freeze();
        ProgressArc.Data = geometry;
    }
}

# Build the notification-area ICO resources from the licensed vector in assets/icon.
# WPF's path parser supports the path commands used by this asset.
param([Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
$svg = [xml][IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\..\assets\icon\playstation.svg'))
$shape = [Windows.Media.Geometry]::Parse($svg.svg.path.d)
$bounds = $shape.Bounds
$sizes = @(16,20,24,28,32,36,40,48,56,64)

foreach ($tone in 'white','black') {
    $brush = if ($tone -eq 'white') { [Windows.Media.Brushes]::White } else { [Windows.Media.Brushes]::Black }
    $frames = @{}
    foreach ($size in $sizes) {
        $edge = 8 * $size
        $scale = $edge / [Math]::Max($bounds.Width,$bounds.Height)
        $x = ($edge - $scale*$bounds.Width)/2 - $scale*$bounds.X
        $y = ($edge - $scale*$bounds.Height)/2 - $scale*$bounds.Y
        $visual = [Windows.Media.DrawingVisual]::new()
        $dc = $visual.RenderOpen()
        $dc.PushTransform([Windows.Media.MatrixTransform]::new($scale,0,0,$scale,$x,$y))
        $dc.DrawGeometry($brush,$null,$shape)
        $dc.Pop()
        $dc.Close()
        $image = [Windows.Media.Imaging.RenderTargetBitmap]::new($edge,$edge,96,96,[Windows.Media.PixelFormats]::Pbgra32)
        $image.Render($visual)
        $frame = [Windows.Media.Imaging.TransformedBitmap]::new($image,[Windows.Media.ScaleTransform]::new(0.125,0.125))
        if ($frame.PixelWidth -ne $size -or $frame.PixelHeight -ne $size) { throw 'Unexpected tray frame size' }
        $png = [Windows.Media.Imaging.PngBitmapEncoder]::new()
        $png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($frame))
        $stream = [IO.MemoryStream]::new()
        try { $png.Save($stream); $frames[$size] = $stream.ToArray() } finally { $stream.Dispose() }
    }
    $file = [IO.File]::Create((Join-Path $Destination "tray-$tone.ico"))
    $out = [IO.BinaryWriter]::new($file)
    try {
        $out.Write([uint16]0); $out.Write([uint16]1); $out.Write([uint16]$sizes.Count)
        $offset = 6 + 16 * $sizes.Count
        foreach ($size in $sizes) {
            $out.Write([byte]$size); $out.Write([byte]$size); $out.Write([uint16]0)
            $out.Write([uint16]1); $out.Write([uint16]32)
            $out.Write([uint32]$frames[$size].Length); $out.Write([uint32]$offset)
            $offset += $frames[$size].Length
        }
        foreach ($size in $sizes) { $out.Write([byte[]]$frames[$size]) }
    } finally { $out.Dispose() }
}

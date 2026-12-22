/// Where a borderless window with content over the page goes (Windows' FloatingWindow), in physical pixels. A visible
/// window that is resized in steps, or resized again to where it already is, shows its bare white ground and an outline
/// in the wrong place for a frame: the Little Window's download card is placed at every report and every second. So the
/// whole move is worked out first, and one that changes nothing isn't made.
public struct FloatingPlacement: Equatable, Sendable {
    public var x: Int, y: Int, width: Int, height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// The window's own frame that puts its client area at `client`, nil when it is there already. `outer`: its frame
    /// now; `inner`: its client area's size now. The two differ by the window's border, unseen left, right and below.
    public static func move(client: FloatingPlacement, outer: FloatingPlacement, inner: (width: Int, height: Int)) -> FloatingPlacement? {
        let border = (width: max(0, outer.width - inner.width), height: max(0, outer.height - inner.height))
        let frame = FloatingPlacement(x: client.x - border.width / 2, y: client.y,
                                      width: client.width + border.width, height: client.height + border.height)
        return frame == outer ? nil : frame
    }
}

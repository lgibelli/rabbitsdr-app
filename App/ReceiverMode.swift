/// Whether the receiver goes round the bands by itself or stays where somebody tuned it. The two must look different at a
/// glance: scanning is green and moving, listening live is red and still, like the light of a studio that is on air.
enum ReceiverMode: Equatable {
    case off, paused, scanning
    /// The frequency and how it's heard, such as "145.65 MHz Narrow FM".
    case live(String)
}

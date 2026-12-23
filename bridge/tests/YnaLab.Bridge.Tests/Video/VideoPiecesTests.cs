using YnaLab.Bridge.Screen;
using YnaLab.Bridge.Screen.Video;

namespace YnaLab.Bridge.Tests.Video;

public class VideoPiecesTests
{
    [Fact]
    public void Delimiters_and_filler_are_taken_out_of_a_picture()
    {
        byte[] unit = [0, 0, 0, 1, 9, 0x10, 0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 1, 0x65, 4, 5, 0, 0, 1, 12, 0xFF, 0xFF, 0x80];
        Assert.Equal([0, 0, 0, 1, 0x67, 1, 2, 0, 0, 0, 1, 0x68, 3, 0, 0, 0, 1, 0x65, 4, 5], AnnexB.Strip(unit));
        Assert.Equal([9, 7, 8, 5, 12], AnnexB.Units(unit).Select(u => u.Type));
        Assert.Empty(AnnexB.Strip([]));
    }

    [Fact]
    public void Pointers_become_pictures()
    {
        // 2x2, one byte per row: first the AND mask, then the XOR one.
        var mono = PointerShape.From([0b01000000, 0b11000000, 0b01000000, 0b10000000], 1, 2, 4, 1, 1, 0)!;
        Assert.Equal((2, 2, 1), (mono.Width, mono.Height, mono.HotX));
        Assert.Equal([0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 0], mono.Rgba);
        // In colour Windows keeps blue first.
        Assert.Equal([3, 2, 1, 200], PointerShape.From([1, 2, 3, 200], 2, 1, 1, 4, 0, 0)!.Rgba);
        Assert.Equal([3, 2, 1, 255], PointerShape.From([1, 2, 3, 0], 4, 1, 1, 4, 0, 0)!.Rgba);
        Assert.Null(PointerShape.From([], 2, 0, 0, 0, 0, 0));
    }

    [Fact]
    public void The_bitrate_follows_the_network()
    {
        var rate = new RateController(8_000_000, 12_000_000, 100_000_000);
        double now = 0;
        void Feed(double seconds, double trip, int bytes)
        {
            for (var end = now + seconds * 1000; now < end; now += 16) rate.OnAck(now, trip, bytes, false);
        }
        Assert.Equal(2, rate.MaxInFlight);
        Feed(8, 5, 16_000);
        Assert.Equal(12_000_000, rate.Bitrate);
        Assert.Equal(3, rate.MaxInFlight);
        Feed(3, 300, 5000);
        Assert.InRange(rate.Bitrate, RateController.MinBps, 2_499_999);
        Assert.Equal(1280, rate.Width(1920));
        Assert.Equal(1024, rate.Width(1024));
        var slow = rate.Bitrate;
        Feed(10, 5, 500); // a still page does not say that the network is better
        Assert.InRange(rate.Bitrate, RateController.MinBps, slow);
        Feed(20, 5, 16_000);
        Assert.Equal(1920, rate.Width(1920));
    }

    /// <summary>The answers of a phone on the mobile network, measured: they come and go, but the best ones stay as good as before.</summary>
    [Fact]
    public void Uneven_answers_are_not_a_full_network()
    {
        double[] trips = [35, 70, 45, 110, 38, 90, 60];
        var rate = new RateController(3_000_000, 12_000_000, 12_000_000);
        double now = 0;
        var n = 0;
        void Feed(double seconds, double more)
        {
            for (var end = now + seconds * 1000; now < end; now += 16) rate.OnAck(now, trips[n++ % trips.Length] + more, rate.Bitrate / 500, false);
        }
        Feed(12, 0);
        Assert.Equal(12_000_000, rate.Bitrate);
        rate.OnAck(now, 900, 6000, false); // one long silence of the radio
        Assert.Equal(12_000_000, rate.Bitrate);
        Feed(2, 100); // now even the best ones are late: it is full
        Assert.InRange(rate.Bitrate, RateController.MinBps, 11_000_000);
    }

    /// <summary>When the signal is almost gone only a few answers a second come back, all of them late.</summary>
    [Fact]
    public void Few_and_late_answers_are_a_full_network_too()
    {
        var rate = new RateController(3_000_000, 12_000_000, 12_000_000);
        double now = 0;
        void Feed(double seconds, double every, double trip, int bytes)
        {
            for (var end = now + seconds * 1000; now < end; now += every) rate.OnAck(now, trip, bytes, false);
        }
        Feed(12, 16, 50, 25_000);
        Assert.Equal(12_000_000, rate.Bitrate);
        Feed(10, 250, 1200, 25_000); // 800 kbps get through
        Assert.InRange(rate.Bitrate, RateController.MinBps, 1_000_000);
    }

    /// <summary>From the home network to a relay: every answer takes longer, for good, and nothing is in the way.</summary>
    [Fact]
    public void A_longer_way_is_not_a_full_network_for_long()
    {
        var rate = new RateController(3_000_000, 12_000_000, 12_000_000);
        double now = 0;
        void Feed(double seconds, double trip)
        {
            for (var end = now + seconds * 1000; now < end; now += 66) rate.OnAck(now, trip, rate.Bitrate / 120, false);
        }
        Feed(15, 35);
        Assert.Equal(12_000_000, rate.Bitrate);
        Feed(45, 110);
        Assert.InRange(rate.Bitrate, 6_000_000, 12_000_000);
    }

    [Fact]
    public void Large_pictures_say_how_fast_the_network_is()
    {
        var rate = new RateController(3_000_000, 12_000_000, 12_000_000);
        Assert.Equal(12_000_000, rate.LinkBps);
        for (var i = 0; i < 60; i++) rate.OnAck(i * 16, 40, 2000, false);
        Assert.Equal(12_000_000, rate.LinkBps);
        for (var i = 0; i < 12; i++) rate.OnAck(1000 + i * 500, 40 + 200, 100_000, i % 2 == 0);
        Assert.InRange(rate.LinkBps, 3_500_000, 4_500_000);
    }

    [Fact]
    public void A_page_that_changes_at_once_starts_light_on_a_slow_network()
    {
        const int pixels = 1920 * 1080;
        Assert.Equal(0, new Lightness().Floor(1000, 1, false, pixels, 50_000_000)); // at home it is there at once
        var look = new Lightness();
        var whole = look.Floor(1000, 1, false, pixels, 10_000_000);
        Assert.InRange(whole, 30, 42);
        // A film, or a page that scrolls: only the first picture.
        for (var now = 1016; now < 2000; now += 16) Assert.Equal(0, look.Floor(now, 1, false, pixels, 10_000_000));
        Assert.Equal(whole, look.Floor(2300, 1, false, pixels, 10_000_000));
        // Small changes are small anyway, and the first picture of all is a whole one.
        Assert.Equal(0, new Lightness().Floor(1000, 0.05, false, pixels, 1_000_000));
        Assert.True(new Lightness().Floor(1000, 0.4, false, pixels, 10_000_000) < whole);
        Assert.Equal(whole, look.Floor(2310, 0, true, pixels, 10_000_000));
        Assert.True(new Lightness().Floor(1000, 1, false, pixels, 3_000_000) > whole);
    }

    [Theory]
    [InlineData(VirtualKey.Left, 0x4B, 1)]
    [InlineData(VirtualKey.Delete, 0x53, 1)]
    [InlineData(VirtualKey.Win, 0x5B, 1)]
    [InlineData(VirtualKey.PrintScreen, 0x37, 1)]
    [InlineData(VirtualKey.Enter, 0x1C, 0)]
    [InlineData(VirtualKey.Shift, 0x2A, 0)]
    public void Keys_have_their_place_on_the_keyboard(VirtualKey key, int scan, uint flags) =>
        Assert.Equal(((ushort)scan, flags), WindowsInputInjector.Physical((ushort)key));

    [Theory]
    [InlineData(1920)]
    [InlineData(3840)]
    [InlineData(5760)]
    [InlineData(1080)]
    public void Every_pixel_can_be_reached(int size)
    {
        for (var i = 0; i < size; i++)
        {
            var value = WindowsInputInjector.Absolute16(i, size);
            Assert.InRange(value, 0, 65535);
            Assert.Equal(i, (int)((long)value * size / 65536));
        }
    }

    [Fact]
    public void The_new_keys_have_a_name()
    {
        Assert.Equal([VirtualKey.Control, VirtualKey.Minus], KeyParser.Parse("ctrl+minus"));
        Assert.Equal([VirtualKey.Control, VirtualKey.Plus], KeyParser.Parse("ctrl+plus"));
        Assert.Equal((ushort)0xB0, (ushort)VirtualKey.NextTrack);
        Assert.Equal((ushort)0xBE, (ushort)VirtualKey.Period);
    }

    [Fact]
    public void Single_pictures_come_only_when_something_changes()
    {
        var screens = new FakeScreens();
        var pictures = new List<EncodedPicture>();
        using var feed = new VideoFeeds(screens).Open(screens.Screens[0], VideoFormat.Jpeg, 1920, 8_000_000, pictures.Add);
        Assert.Equal((2560, 1440, 16, 9), (feed.Format.Width, feed.Format.Height, feed.Format.VideoWidth, feed.Format.VideoHeight));
        Assert.Equal(FeedStep.Picture, feed.Wait(1));
        feed.Encode(false, 0);
        Assert.Equal([0xFF, 0xD8], Assert.Single(pictures).Data[..2].ToArray());
        Assert.True(pictures[0].IsKey);
        Assert.Equal(FeedStep.Nothing, feed.Wait(1));
        Assert.Equal(FeedStep.Nothing, feed.Wait(500));
        screens.Fill = 0x90;
        Assert.Equal(FeedStep.Picture, feed.Wait(500));
    }
}

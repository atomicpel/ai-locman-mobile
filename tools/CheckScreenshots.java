import java.awt.image.BufferedImage;
import java.nio.file.Path;
import java.util.LinkedHashMap;
import java.util.List;
import javax.imageio.ImageIO;

class CheckScreenshots {
    public static void main(String[] args) throws Exception {
        ImageIO.setUseCache(false);
        var frames = new LinkedHashMap<String, int[]>();
        int width = 0, height = 0;
        for (String name : List.of("01-chat", "02-limit", "03-draft")) {
            var file = Path.of(args[0], name + ".png").toFile();
            BufferedImage image;
            try (var input = ImageIO.createImageInputStream(file)) {
                var reader = ImageIO.getImageReadersByFormatName("PNG").next();
                try {
                    reader.setInput(input);
                    image = reader.read(0);
                } finally {
                    reader.dispose();
                }
            }
            if (frames.isEmpty()) {
                width = image.getWidth();
                height = image.getHeight();
            } else if (image.getWidth() != width || image.getHeight() != height) {
                throw new IllegalStateException(name + ": unexpected screen size");
            }
            int[] pixels = image.getRGB(0, 0, width, height, null, 0, width);
            for (int index = 0; index < pixels.length; index++) {
                pixels[index] &= 0xffffff;
            }
            int margin = width * (height / 16);
            int end = pixels.length - margin;
            int minimum = Math.max(1, (end - margin) / 1000);
            if (differences(pixels, null, margin, end) < minimum) {
                throw new IllegalStateException(name + ": blank screen");
            }
            for (var previous : frames.entrySet()) {
                if (differences(pixels, previous.getValue(), margin, end) < minimum) {
                    throw new IllegalStateException(name + ": unchanged since " + previous.getKey());
                }
            }
            frames.put(name, pixels);
            System.out.println(name + ": OK " + width + "x" + height);
        }
    }

    static int differences(int[] pixels, int[] previous, int start, int end) {
        int count = 0;
        for (int index = start; index < end; index++) {
            if (pixels[index] != (previous == null ? pixels[start] : previous[index])) count++;
        }
        return count;
    }
}

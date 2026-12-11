package android.content.pm;

/** 极简 Signature：只保证 toCharsString() 不炸 */
public class Signature {
    private final String text;
    public Signature(String text) { this.text = text == null ? "" : text; }
    public String toCharsString() { return text; }
    public byte[] toByteArray() { return text.getBytes(java.nio.charset.StandardCharsets.UTF_8); }
}

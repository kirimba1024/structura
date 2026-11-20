package dev.structura.tools;

import com.google.gson.*;

final class NativeNumericInputs {
    static Object tag(String type, String text, String key) throws Exception {
        Class<?> tag = Class.forName("ub"), valueType; Object value;
        switch (type) {
            case "byte" -> { valueType = byte.class; value = Byte.valueOf(text); }
            case "short" -> { valueType = short.class; value = Short.valueOf(text); }
            case "int" -> { valueType = int.class; value = Integer.valueOf(text); }
            case "long" -> { valueType = long.class; value = Long.valueOf(text); }
            case "float" -> { valueType = float.class; value = Float.valueOf(text); }
            case "double" -> { valueType = double.class; value = Double.valueOf(text); }
            default -> { valueType = String.class; value = text; }
        }
        Object data = tag.getConstructor().newInstance(); tag.getMethod("a", String.class, valueType).invoke(data, key, value); return data;
    }
    static JsonArray capture() throws Exception {
        JsonArray out = new JsonArray(); Class<?> tag = Class.forName("ub");
        String[][] inputs = {{"byte", "127"}, {"short", "-1"}, {"int", "65535"}, {"int", "65536"}, {"int", "65537"},
            {"long", "9007199254740993"}, {"long", "65536"}, {"float", "0.5"}, {"float", "-0.5"}, {"float", "NaN"},
            {"float", "Infinity"}, {"float", "-Infinity"}, {"double", "65537.75"}, {"double", "-65535.25"},
            {"double", "-2147483649"}, {"double", "NaN"}, {"double", "Infinity"}, {"double", "-Infinity"}, {"string", "12"}};
        for (String[] input : inputs) {
            Object data = tag(input[0], input[1], "DeathTime");
            JsonObject sample = new JsonObject(); sample.addProperty("type", input[0]); sample.addProperty("value", input[1]);
            sample.addProperty("ticks", (Short)tag.getMethod("g", String.class).invoke(data, "DeathTime"));
            sample.addProperty("integer", (Integer)tag.getMethod("h", String.class).invoke(data, "DeathTime")); out.add(sample);
        }
        return out;
    }
}

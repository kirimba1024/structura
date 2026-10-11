package dev.structura.tools;
import java.lang.reflect.*;
import java.nio.file.*;
import com.mojang.serialization.*;
import com.mojang.datafixers.*;
import com.google.gson.*;
public class ExtractLegacyStates {
 public static void main(String[] args) throws Exception {
  Class.forName("ab").getMethod("a").invoke(null);
  Field field=Class.forName("bbh").getDeclaredField("c"); field.setAccessible(true);
  Dynamic<?>[] states=(Dynamic<?>[])field.get(null);
  DataFixer fixer=(DataFixer)Class.forName("azx").getMethod("a").invoke(null);
  DSL.TypeReference type=()->"block_state";
  JsonObject result=new JsonObject();
  for(int i=0;i<states.length;i++) if(states[i]!=null) {
   Dynamic<?> state=fixer.update(type,states[i],1451,3955);
   result.add(Integer.toString(i),state.convert(JsonOps.INSTANCE).getValue());
  }
  Files.writeString(Path.of(args[0]),new Gson().toJson(result));
  System.out.println(result.size());System.exit(0);
 }
}

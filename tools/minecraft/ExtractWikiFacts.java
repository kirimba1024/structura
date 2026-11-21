package dev.structura.tools;

import com.google.gson.*;
import com.mojang.serialization.*;
import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;

public class ExtractWikiFacts {
    static DynamicOps<?> ops;
    static Class<?> type(String name) throws Exception { return Class.forName(name); }
    static String identifier(Object registry,Object value) throws Exception {
        return type("jz").getMethod("b",Object.class).invoke(registry,value).toString();
    }
    static Iterable<?> registry(String name) throws Exception { return (Iterable<?>) type("lt").getField(name).get(null); }
    static Object registryValue(String name) throws Exception { return type("lt").getField(name).get(null); }
    static JsonElement encoded(Object value) throws Exception {
        DataResult<?> result=(DataResult<?>) type("ks").getMethod("a",DynamicOps.class).invoke(value,ops);
        return (JsonElement) result.getOrThrow();
    }
    static void write(Path root,String name,JsonObject value) throws Exception {
        byte[] bytes=new Gson().toJson(value).getBytes(java.nio.charset.StandardCharsets.UTF_8);
        if(bytes.length>512*1024)throw new IllegalStateException("Native facts exceed their file budget: "+name);
        Files.write(root.resolve(name+".json"),bytes);
    }
    public static void main(String[] args) throws Exception {
        type("ab").getMethod("a").invoke(null);
        type("akt").getMethod("a").invoke(null);
        Object lookup=type("pd").getMethod("a").invoke(null);
        ops=(DynamicOps<?>)type("jo$a").getMethod("a",DynamicOps.class).invoke(lookup,JsonOps.INSTANCE);
        Path root=Path.of(args[0]);Files.createDirectories(root);
        Object components=registryValue("aq"),blocks=registryValue("e"),items=registryValue("g"),entities=registryValue("f"),effects=registryValue("d");
        for(String candidate:new String[]{"aq","au"}) {
            Object test=registryValue(candidate);
            Object item=registry("g").iterator().next();
            for(Object component:(Iterable<?>)type("cul").getMethod("p").invoke(item)) {
                Object key=type("ks").getMethod("a").invoke(component);
                Object id=type("jz").getMethod("b",Object.class).invoke(test,key);
                if(id!=null)components=test;
            }
        }
        JsonObject blockFacts=new JsonObject();
        Object origin=type("jd").getField("c").get(null);
        Object fire=null;
        for(Object block:registry("e"))if(identifier(blocks,block).equals("minecraft:fire"))fire=block;
        if(fire==null)throw new IllegalStateException("Native fire block is missing");
        Method canCatchFire=type("diy").getDeclaredMethod("f",type("dtc"));canCatchFire.setAccessible(true);
        for(Object block:registry("e")) {
            Object state=type("dfy").getMethod("o").invoke(block);
            JsonObject row=new JsonObject();
            row.addProperty("hardness",(Number)type("dtb$a").getMethod("h",type("dcc"),type("jd")).invoke(state,null,origin));
            row.addProperty("blastResistance",(Number)type("dfy").getMethod("e").invoke(block));
            row.addProperty("light",(Number)type("dtb$a").getMethod("h").invoke(state));
            row.addProperty("correctToolRequired",(Boolean)type("dtb$a").getMethod("y").invoke(state));
            row.addProperty("canCatchFire",(Boolean)canCatchFire.invoke(fire,state));
            Object loot=type("dtb").getMethod("v").invoke(block);
            row.addProperty("lootTable",type("akq").getMethod("a").invoke(loot).toString());
            blockFacts.add(identifier(blocks,block),row);
        }
        JsonObject itemFacts=new JsonObject();
        for(Object item:registry("g")) {
            Object stack=type("cuq").getConstructor(type("dcv")).newInstance(item);
            JsonObject row=new JsonObject();
            row.addProperty("stack",(Number)type("cuq").getMethod("j").invoke(stack));
            row.addProperty("durability",(Number)type("cuq").getMethod("o").invoke(stack));
            for(Object component:(Iterable<?>)type("cul").getMethod("p").invoke(item)) {
                Object key=type("ks").getMethod("a").invoke(component);
                String id=identifier(components,key);
                if(Set.of("minecraft:food","minecraft:tool","minecraft:attribute_modifiers").contains(id))row.add(id.substring(10),encoded(component));
            }
            itemFacts.add(identifier(items,item),row);
        }
        JsonObject entityFacts=new JsonObject();
        Object health=null;
        for(Field field:type("buw").getFields()) {
            if(field.getType()!=type("jm"))continue;
            Object holder=field.get(null),value=type("jm").getMethod("a").invoke(holder);
            if(identifier(registryValue("s"),value).equals("minecraft:generic.max_health"))health=holder;
        }
        if(health==null)throw new IllegalStateException("Native maximum-health attribute is missing");
        for(Object entity:registry("f")) {
            JsonObject row=new JsonObject();
            if((Boolean)type("bux").getMethod("b",type("bsx")).invoke(null,entity)) {
                Object supplier=type("bux").getMethod("a",type("bsx")).invoke(null,entity);
                row.addProperty("baseHealth",(Number)type("buv").getMethod("b",type("jm")).invoke(supplier,health));
            }
            entityFacts.add(identifier(entities,entity),row);
        }
        JsonObject effectFacts=new JsonObject();
        for(Object effect:registry("d")) {
            JsonObject row=new JsonObject();
            row.addProperty("category",((Enum<?>)type("brx").getMethod("f").invoke(effect)).ordinal());
            row.addProperty("instant",(Boolean)type("brx").getMethod("a").invoke(effect));
            effectFacts.add(identifier(effects,effect),row);
        }
        write(root,"blocks",blockFacts);write(root,"items",itemFacts);write(root,"entities",entityFacts);write(root,"effects",effectFacts);
        System.out.println("Wiki facts: "+blockFacts.size()+" blocks, "+itemFacts.size()+" items, "+entityFacts.size()+" entities, "+effectFacts.size()+" effects");
    }
}

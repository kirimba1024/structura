package dev.structura.tools;
import java.lang.reflect.*;
import java.util.*;

public final class ExtractBlockEntityDefaults {
    static String q(Object v) { return "\"" + v.toString().replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n") + "\""; }
    static byte[] binary(Object data) throws Exception {
        java.io.ByteArrayOutputStream buffer = new java.io.ByteArrayOutputStream();
        java.io.DataOutputStream out = new java.io.DataOutputStream(buffer);
        out.writeByte(10); out.writeUTF("");
        data.getClass().getMethod("a",java.io.DataOutput.class).invoke(data,out);
        return buffer.toByteArray();
    }
    static String properties(Object state) {
        String value=state.toString();
        return value.contains("[") ? value.substring(value.indexOf('[')+1,value.length()-1) : "";
    }
    public static void main(String[] args) throws Exception {
        String[] c = args[0].split(",");
        Class.forName(c[0]).getMethod("a").invoke(null);
        Class.forName(c[1]).getMethod("a").invoke(null);
        Class<?> type = Class.forName(c[2]), block = Class.forName(c[3]), state = Class.forName(c[4]);
        Class<?> posClass = Class.forName(c[5]), nbtClass = Class.forName(c[6]), entityClass = Class.forName(c[7]);
        boolean legacy = c[8].equals("none");
        Class<?> providerClass = legacy ? null : Class.forName(c[8]);
        Object provider = legacy ? null : Class.forName(c[11]).getMethod("a",Class.forName(c[12])).invoke(null,Class.forName(c[9]).getField(c[10]).get(null));
        Object pos = posClass.getConstructor(int.class,int.class,int.class).newInstance(0,0,0);
        Field valid = Arrays.stream(type.getDeclaredFields()).filter(f->f.getType()==Set.class).findFirst().orElseThrow();
        valid.setAccessible(true);
        Method save = legacy ? entityClass.getMethod("o") : entityClass.getMethod("b",providerClass);
        Method load = legacy ? entityClass.getMethod("a",posClass,state,nbtClass) : entityClass.getMethod("a",posClass,state,nbtClass,providerClass);
        Map<String,Set<String>> result = new TreeMap<>();
        Object profile = nbtClass.getConstructor().newInstance(), variantProfile = nbtClass.getConstructor().newInstance();
        Method put = Arrays.stream(nbtClass.getMethods()).filter(m->m.getName().equals("a") && m.getParameterCount()==2 && m.getParameterTypes()[0]==String.class && m.getParameterTypes()[1].isAssignableFrom(nbtClass)).findFirst().orElseThrow();
        StringJoiner checks = new StringJoiner(",", "[", "]");
        for (Field f : type.getFields()) {
            if (f.getType()!=type || !Modifier.isStatic(f.getModifiers())) continue;
            Object value = f.get(null);
            String id = type.getMethod("a",type).invoke(null,value).toString();
            Set<String> blocks = new TreeSet<>();
            for (Object b : (Set<?>)valid.get(value)) {
                String name = b.toString().replace("Block{", "").replace("}", "");
                blocks.add(name);
                try {
                    Object st = block.getMethod("o").invoke(b);
                    Object entity = b.getClass().getMethod("a",posClass,state).invoke(b,pos,st);
                    if (entity==null) { nbtClass.getMethod("a",String.class,byte.class).invoke(profile,name,(byte)0); checks.add("{\"block\":"+q(name)+",\"id\":"+q(id)+",\"transient\":true}"); continue; }
                    Object data = legacy ? save.invoke(entity) : save.invoke(entity,provider);
                    put.invoke(profile,name,data);
                    Object definition = block.getMethod(legacy ? "n" : "l").invoke(b);
                    java.util.List<?> states = (java.util.List<?>)definition.getClass().getMethod("a").invoke(definition);
                    StringJoiner variants = new StringJoiner(",", "[", "]");
                    Object variantValues = nbtClass.getConstructor().newInstance();
                    int variantsFound=0;
                    for (Object variant : states) {
                        Object other = b.getClass().getMethod("a",posClass,state).invoke(b,pos,variant);
                        Object otherData = legacy ? save.invoke(other) : save.invoke(other,provider);
                        if (!data.equals(otherData)) {
                            String[] keys=properties(variant).split(","); Arrays.sort(keys);
                            put.invoke(variantValues,String.join(",",keys),otherData); variantsFound++;
                            variants.add("{\"state\":"+q(variant)+",\"data\":"+q(otherData)+"}");
                        }
                    }
                    if (variantsFound>0) {
                        Object entry = nbtClass.getConstructor().newInstance(), defaults = nbtClass.getConstructor().newInstance();
                        for (String pair : properties(st).split(",")) { String[] kv=pair.split("=",2); nbtClass.getMethod("a",String.class,String.class).invoke(defaults,kv[0],kv[1]); }
                        put.invoke(entry,"properties",defaults); put.invoke(entry,"values",variantValues); put.invoke(variantProfile,name,entry);
                    }
                    Object minimal = nbtClass.getConstructor().newInstance();
                    nbtClass.getMethod("a",String.class,String.class).invoke(minimal,"id",id);
                    for (String axis : new String[]{"x","y","z"}) nbtClass.getMethod("a",String.class,int.class).invoke(minimal,axis,0);
                    Object loaded = legacy ? load.invoke(null,pos,st,minimal) : load.invoke(null,pos,st,minimal,provider);
                    Object round = legacy ? load.invoke(null,pos,st,data) : load.invoke(null,pos,st,data,provider);
                    Object serialized = loaded==null ? null : legacy ? save.invoke(loaded) : save.invoke(loaded,provider);
                    Object roundSerialized = round==null ? null : legacy ? save.invoke(round) : save.invoke(round,provider);
                    checks.add("{\"factory_nbt\":"+q(Base64.getEncoder().encodeToString(binary(data)))+",\"variants_checked\":"+states.size()+",\"different_defaults\":"+variants+",\"block\":"+q(name)+",\"id\":"+q(id)+",\"factory_roundtrip\":"+(round!=null)+",\"factory\":"+q(data)+",\"factory_loaded\":"+(roundSerialized==null?"null":q(roundSerialized))+",\"minimal_loaded\":"+(loaded!=null)+",\"loaded\":"+(serialized==null?"null":q(serialized))+"}");
                } catch(Throwable ex) {
                    checks.add("{\"block\":"+q(name)+",\"id\":"+q(id)+",\"error\":"+q(ex.getCause()==null?ex:ex.getCause())+"}");
                }
            }
            result.put(id,blocks);
        }
        StringJoiner entries = new StringJoiner(",", "{", "}");
        for (var e : result.entrySet()) {
            StringJoiner names = new StringJoiner(",", "[", "]");
            for (String name : e.getValue()) names.add(q(name));
            entries.add(q(e.getKey())+":"+names);
        }
        Class.forName(c[1]).getMethod("a",String.class).invoke(null,"BLOCK_ENTITIES="+entries);
        Class.forName(c[1]).getMethod("a",String.class).invoke(null,"DEFAULT_CHECKS="+checks);
        Object root = nbtClass.getConstructor().newInstance();
        put.invoke(root,"defaults",profile); put.invoke(root,"variants",variantProfile);
        Class.forName(c[1]).getMethod("a",String.class).invoke(null,"PROFILE_NBT="+Base64.getEncoder().encodeToString(binary(root)));
    }
}

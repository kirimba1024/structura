package dev.structura.tools;
import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;
import java.util.stream.*;
import java.util.zip.*;
import com.google.gson.*;

public class ExtractCreativeCatalog {
    static boolean modern;
    static String n(String legacy,String named) { return modern?named:legacy; }
    static Class<?> type(String legacy,String named) throws Exception { return Class.forName(n(legacy,named)); }
    static final Map<Object,Object> wrappers = new IdentityHashMap<>();
    static ZipFile jar;
    static Class<?> location, key, tag, lookup, provider, named, holder;
    static Constructor<?> namedConstructor;
    static Method bindNamed, bindHolder;
    static Object location(String name) throws Exception { return location.getMethod(n("a","parse"),String.class).invoke(null,name); }
    static JsonObject json(String path) throws Exception {
        ZipEntry entry=jar.getEntry(path);
        if(entry==null)return null;
        try(var input=jar.getInputStream(entry);var reader=new java.io.InputStreamReader(input,java.nio.charset.StandardCharsets.UTF_8)) {
            return JsonParser.parseReader(reader).getAsJsonObject();
        }
    }
    static Set<String> members(String id,Map<String,JsonObject> definitions,Set<String> seen) {
        if(!seen.add(id))throw new IllegalStateException("Cyclic tag "+id);
        JsonObject definition=definitions.get(id);
        if(definition==null)throw new IllegalStateException("Missing required tag "+id);
        Set<String> values=new LinkedHashSet<>();
        for(JsonElement node:definition.getAsJsonArray("values")) {
            String value=node.isJsonPrimitive()?node.getAsString():node.getAsJsonObject().get("id").getAsString();
            boolean required=node.isJsonPrimitive()||!node.getAsJsonObject().has("required")||node.getAsJsonObject().get("required").getAsBoolean();
            if(value.startsWith("#")) {
                String target=value.substring(1);if(!target.contains(":"))target="minecraft:"+target;
                if(required||definitions.containsKey(target))values.addAll(members(target,definitions,new HashSet<>(seen)));
            } else values.add(value.contains(":")?value:"minecraft:"+value);
        }
        return values;
    }
    static Object wrap(Object original,Object registryKey) throws Exception {
        if(wrappers.containsKey(original))return wrappers.get(original);
        String registry=key.getMethod(n("a","identifier")).invoke(registryKey).toString();
        String[] parts=registry.split(":",2);String prefix="data/"+parts[0]+"/tags/"+parts[1]+"/";
        Map<String,JsonObject> definitions=new LinkedHashMap<>();
        for(ZipEntry entry:Collections.list(jar.entries())) {
            String path=entry.getName();if(path.startsWith(prefix)&&path.endsWith(".json"))
                definitions.put(parts[0]+":"+path.substring(prefix.length(),path.length()-5),json(path));
        }
        Map<Object,Object> sets=new HashMap<>();Map<Object,Set<Object>> memberships=new IdentityHashMap<>();
        Object wrapped=Proxy.newProxyInstance(lookup.getClassLoader(),new Class<?>[]{lookup},(proxy,method,args)-> {
            if(args!=null&&args.length==1&&tag.isInstance(args[0])) {
                Object value=sets.get(args[0]);
                if(method.getReturnType()==Optional.class)return Optional.ofNullable(value);
                if(value==null)throw new IllegalStateException("Missing tag "+args[0]);
                return value;
            }
            if(method.getName().equals(n("d","listTags"))&&method.getParameterCount()==0)return sets.values().stream();
            try { return method.invoke(original,args); } catch(InvocationTargetException failure) { throw failure.getCause(); }
        });
        wrappers.put(original,wrapped);
        Method find=type("jn","net.minecraft.core.HolderGetter").getMethod(n("a","get"),key);
        for(String id:definitions.keySet()) {
            Object tagKey=tag.getMethod(n("a","create"),key,location).invoke(null,registryKey,location(id));
            List<Object> entries=new ArrayList<>();
            for(String value:members(id,definitions,new HashSet<>())) {
                Object entryKey=key.getMethod(n("a","create"),key,location).invoke(null,registryKey,location(value));
                Optional<?> found=(Optional<?>)find.invoke(original,entryKey);
                if(found.isEmpty())throw new IllegalStateException("Missing tag entry "+value+" in "+id);
                Object entry=found.get();entries.add(entry);memberships.computeIfAbsent(entry,unused->new HashSet<>()).add(tagKey);
            }
            Object set=namedConstructor.newInstance(wrapped,tagKey);bindNamed.invoke(set,entries);sets.put(tagKey,set);
        }
        for(Object entry:((Stream<?>)type("jo","net.minecraft.core.HolderLookup").getMethod(n("b","listElements")).invoke(original)).toList())
            bindHolder.invoke(entry,memberships.getOrDefault(entry,Set.of()));
        return wrapped;
    }
    public static void main(String[] args) throws Exception {
        modern=args.length>2&&args[2].equals("named");
        jar=new ZipFile(args[0]);
        type("ab","net.minecraft.SharedConstants").getMethod(n("a","tryDetectVersion")).invoke(null);type("akt","net.minecraft.server.Bootstrap").getMethod(n("a","bootStrap")).invoke(null);
        location=type("akr","net.minecraft.resources.Identifier");key=type("akq","net.minecraft.resources.ResourceKey");tag=type("awu","net.minecraft.tags.TagKey");lookup=type("jo$b","net.minecraft.core.HolderLookup$RegistryLookup");provider=type("jo$a","net.minecraft.core.HolderLookup$Provider");named=type("jq$c","net.minecraft.core.HolderSet$Named");holder=type("jm$c","net.minecraft.core.Holder$Reference");
        namedConstructor=named.getDeclaredConstructor(type("jp","net.minecraft.core.HolderOwner"),tag);namedConstructor.setAccessible(true);
        bindNamed=named.getDeclaredMethod(n("b","bind"),List.class);bindNamed.setAccessible(true);
        bindHolder=holder.getDeclaredMethod(n("a","bindTags"),Collection.class);bindHolder.setAccessible(true);
        Object access=type("pd","net.minecraft.data.registries.VanillaRegistries").getMethod(n("a","createWorldLookup")).invoke(null);
        Map<Object,Object> lookups=new HashMap<>();
        for(Object registryKey:((Stream<?>)provider.getMethod(n("a","listRegistryKeys")).invoke(access)).toList()) {
            Optional<?> value=(Optional<?>)provider.getMethod(n("a","lookup"),key).invoke(access,registryKey);
            if(value.isPresent())lookups.put(registryKey,wrap(value.get(),registryKey));
        }
        Object withTags=Proxy.newProxyInstance(provider.getClassLoader(),new Class<?>[]{provider},(proxy,method,values)-> {
            if(values!=null&&values.length==1&&key.isInstance(values[0])) {
                Object found=lookups.get(values[0]);return method.getReturnType()==Optional.class?Optional.ofNullable(found):found;
            }
            return method.invoke(access,values);
        });
        if(modern) {
            Object initializers=Class.forName("net.minecraft.core.registries.BuiltInRegistries").getField("DATA_COMPONENT_INITIALIZERS").get(null);
            for(Object pending:(List<?>)initializers.getClass().getMethod("build",provider).invoke(initializers,withTags))
                Class.forName("net.minecraft.core.component.DataComponentInitializers$PendingComponents").getMethod("apply").invoke(pending);
        }
        Class<?> registry=type("jz","net.minecraft.core.Registry"),tab=type("cta","net.minecraft.world.item.CreativeModeTab"),stack=type("cuq","net.minecraft.world.item.ItemStack");
        Object flags=type("cpn","net.minecraft.world.flag.FeatureFlags").getField(n("g","DEFAULT_FLAGS")).get(null),tabs=type("lt","net.minecraft.core.registries.BuiltInRegistries").getField(n("am","CREATIVE_MODE_TAB")).get(null),items=type("lt","net.minecraft.core.registries.BuiltInRegistries").getField(n("g","ITEM")).get(null);
        Method item=stack.getMethod(n("g","getItem")),id=registry.getMethod(n("b","getKey"),Object.class);
        JsonObject result=new JsonObject();
        for(boolean operator:new boolean[]{false,true}) {
            type("ctb","net.minecraft.world.item.CreativeModeTabs").getMethod(n("a","tryRebuildTabContents"),type("cpl","net.minecraft.world.flag.FeatureFlagSet"),boolean.class,provider).invoke(null,flags,operator,withTags);
            JsonArray groups=new JsonArray();
            for(Object group:(List<?>)type("ctb","net.minecraft.world.item.CreativeModeTabs").getMethod(n("d","allTabs")).invoke(null)) {
                JsonObject value=new JsonObject();value.addProperty("id",id.invoke(tabs,group).toString());
                value.addProperty("label",type("wz","net.minecraft.network.chat.Component").getMethod("getString").invoke(tab.getMethod(n("a","getDisplayName")).invoke(group)).toString());value.addProperty("icon",id.invoke(items,item.invoke(tab.getMethod(n("b","getIconItem")).invoke(group))).toString());
                value.addProperty("row",tab.getMethod(n("g","row")).invoke(group).toString());value.addProperty("column",(Integer)tab.getMethod(n("f","column")).invoke(group));value.addProperty("type",tab.getMethod(n("k","getType")).invoke(group).toString());
                JsonArray entries=new JsonArray();for(Object entry:(Collection<?>)tab.getMethod(n("l","getDisplayItems")).invoke(group))entries.add(id.invoke(items,item.invoke(entry)).toString());value.add("entries",entries);groups.add(value);
            }
            result.add(operator?"operator":"vanilla",groups);
        }
        JsonObject colors=new JsonObject();
        if(!modern) {
        Class<?> eggs=Class.forName("cwa");
        for(Object value:((Stream<?>)registry.getMethod(n("t","stream")).invoke(items)).toList()) {
            if(!eggs.isInstance(value))continue;
            JsonArray layers=new JsonArray();for(int i=0;i<2;i++)layers.add((Integer)eggs.getMethod("a",int.class).invoke(value,i));
            colors.add(id.invoke(items,value).toString(),layers);
        }
        for(String[] map:new String[][]{{"dcu","grass"},{"dcq","foliage"}}) {
            try(var input=jar.getInputStream(jar.getEntry("assets/minecraft/textures/colormap/"+map[1]+".png"))) {
                var image=javax.imageio.ImageIO.read(input);
                Class.forName(map[0]).getMethod("a",int[].class).invoke(null,(Object)image.getRGB(0,0,image.getWidth(),image.getHeight(),null,0,image.getWidth()));
            }
        }
        Object blockColors=Class.forName("fhq").getMethod("a").invoke(null);
        Object itemColors=Class.forName("fhu").getMethod("a",Class.forName("fhq")).invoke(null,blockColors);
        for(Object value:((Stream<?>)registry.getMethod(n("t","stream")).invoke(items)).toList()) {
            Object defaultStack=stack.getConstructor(type("dcv","net.minecraft.world.level.ItemLike")).newInstance(value);
            JsonArray layers=new JsonArray();boolean colored=false;
            for(int i=0;i<5;i++) {
                int tint=(Integer)Class.forName("fhu").getMethod("a",stack,int.class).invoke(itemColors,defaultStack,i);
                layers.add(tint&0x00ffffff);colored|=(tint&0x00ffffff)!=0x00ffffff;
            }
            if(colored)colors.add(id.invoke(items,value).toString(),layers);
        }
        }
        result.add("itemTints",colors);
        JsonObject blockItems=new JsonObject();Object blocks=type("lt","net.minecraft.core.registries.BuiltInRegistries").getField(n("e","BLOCK")).get(null);
        for(Object value:((Stream<?>)registry.getMethod(n("t","stream")).invoke(blocks)).toList()) {
            Object asItem=type("dcv","net.minecraft.world.level.ItemLike").getMethod(n("r","asItem")).invoke(value);
            String itemId=id.invoke(items,asItem).toString();
            if(!itemId.equals("minecraft:air"))blockItems.addProperty(id.invoke(blocks,value).toString(),itemId);
        }
        result.add("blockItems",blockItems);
        Files.writeString(Path.of(args[1]),new GsonBuilder().setPrettyPrinting().create().toJson(result));
    }
}
